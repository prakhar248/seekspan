import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../endpoint.dart';
import 'records.dart';

enum DiscoveryFailure implements Exception {
  busy,
  unavailable,
  permission,
  socket,
  networkChanged,
}

abstract interface class DiscoveryLink {
  Future<void> open(
    LanEndpoint local,
    void Function(Uint8List, InternetAddress) receive,
    void Function(DiscoveryFailure) failed,
  );
  void send(Uint8List bytes);
  Future<void> close();
}

/// Stateful, explicitly started and stopped. Polling the immutable snapshot
/// avoids buffering events for a paused or absent UI consumer.
class DiscoveryService {
  DiscoveryService(this._link, {Duration Function()? elapsed})
    : _elapsed = elapsed ?? _clock();
  static Duration Function() _clock() {
    final clock = Stopwatch()..start();
    return () => clock.elapsed;
  }

  final DiscoveryLink _link;
  final Duration Function() _elapsed;
  final _peers = <String, ({Observation peer, Duration until})>{};
  static const capacity = 32;
  DiscoveryFailure? _failure;
  DiscoveryFailure? get failure => _failure;
  DiscoveryRecords? _records;
  Future<void>? _opening, _stopping;
  Timer? _timer;
  Duration _nextAnswer = Duration.zero;
  Duration _nextQuery = Duration.zero;
  bool get active => _timer != null;

  List<Observation> get observations {
    _expire();
    return List.unmodifiable(_peers.values.map((p) => p.peer));
  }

  void _expire() {
    final now = _elapsed();
    _peers.removeWhere((_, v) => now >= v.until);
  }

  Future<void> start(LanEndpoint local) async {
    if (_opening != null || _stopping != null || active) {
      throw DiscoveryFailure.busy;
    }
    _failure = null;
    final records = DiscoveryRecords(ephemeralLabel(), local);
    _records = records;
    try {
      await (_opening = _link.open(
        local,
        (packet, from) {
          if (_records == records && active) _receive(records, packet, from);
        },
        (error) {
          if (_records == records) _fail(error);
        },
      ));
      if (_records != records) throw _failure ?? DiscoveryFailure.unavailable;
      _nextAnswer = _elapsed() + const Duration(seconds: 1);
      _nextQuery = _elapsed() + const Duration(seconds: 5);
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => refresh());
      _link.send(records.advertisement);
      _link.send(records.query);
    } catch (e) {
      _failure ??= e is DiscoveryFailure ? e : DiscoveryFailure.socket;
      await stop();
      throw _failure!;
    } finally {
      _opening = null;
    }
  }

  /// A query or its answer can be lost on Wi-Fi. Refresh the complete
  /// record independently, sharing the query-response rate limit.
  void refresh() {
    _expire();
    final records = _records;
    if (records == null || !active || _elapsed() < _nextQuery) return;
    _nextQuery = _elapsed() + const Duration(seconds: 5);
    _announce(records);
    if (active) _send(records.query);
  }

  void _announce(DiscoveryRecords records) {
    if (_elapsed() < _nextAnswer) return;
    _nextAnswer = _elapsed() + const Duration(seconds: 1);
    _send(records.advertisement);
  }

  void _send(Uint8List data) {
    try {
      _link.send(data);
    } catch (_) {
      _fail(DiscoveryFailure.socket);
    }
  }

  void _fail(DiscoveryFailure error) {
    _failure = error;
    unawaited(stop());
  }

  void _receive(
    DiscoveryRecords records,
    Uint8List bytes,
    InternetAddress from,
  ) {
    final now = _elapsed();
    switch (records.resolve(bytes, from)) {
      case Browse():
        _announce(records);
      case Lost(:final label):
        if (_peers[label]?.peer.endpoint.address == from) _peers.remove(label);
      case Observation peer:
        _peers.remove(peer.label);
        if (_peers.length == capacity) _peers.remove(_peers.keys.first);
        _peers[peer.label] = (peer: peer, until: now + peer.ttl);
      case null:
        break;
    }
  }

  Future<void> stop() =>
      _stopping ??= _stop().whenComplete(() => _stopping = null);

  Future<void> _stop() async {
    final running = active;
    final records = _records;
    _records = null;
    _timer?.cancel();
    _timer = null;
    _peers.clear();
    if (records == null) return;
    try {
      await _opening;
    } catch (_) {
      /* partial start */
    }
    if (running && _failure == null) {
      try {
        _link.send(records.goodbye);
      } catch (_) {
        _failure = DiscoveryFailure.socket;
      }
    }
    try {
      await _link.close();
    } catch (_) {
      _failure = DiscoveryFailure.socket;
    }
  }
}

/// Only the multicast receive socket uses wildcard binding. Limit membership
/// and egress to the explicitly selected interface, never the default route.
class MdnsLink implements DiscoveryLink {
  MdnsLink({this.multicast});
  final Future<void> Function(bool)? multicast;
  static final _group = InternetAddress('224.0.0.251');
  static const _port = 5353;
  RawDatagramSocket? _socket;
  Uint8List? _pending;
  int _deferred = 0;
  int get deferredWrites => _deferred;
  Timer? _watch;
  bool _held = false;

  @override
  Future<void> open(
    LanEndpoint local,
    void Function(Uint8List, InternetAddress) receive,
    void Function(DiscoveryFailure) failed,
  ) async {
    final nic = await local.interface();
    if (nic == null || local.address.isLoopback) {
      throw DiscoveryFailure.unavailable;
    }
    if (Platform.isAndroid) {
      try {
        await multicast!(true);
        _held = true;
      } catch (_) {
        throw DiscoveryFailure.permission;
      }
    }
    final socket = _socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      _port,
      reuseAddress: true,
      ttl: 1,
    );
    socket.setRawOption(
      RawSocketOption(
        RawSocketOption.levelIPv4,
        RawSocketOption.IPv4MulticastInterface,
        local.address.rawAddress,
      ),
    );
    socket.joinMulticast(_group, nic);
    socket.writeEventsEnabled = false;
    var budget = 64;
    socket.listen(
      (event) {
        if (_socket != socket) return;
        if (event == RawSocketEvent.write) {
          final bytes = _pending;
          _pending = null;
          // A single retry per packet. A second would-block drops this
          // hint and the next refresh can supply it again.
          if (bytes != null) {
            try {
              socket.send(bytes, _group, _port);
            } catch (_) {
              failed(DiscoveryFailure.socket);
            }
          }
          return;
        }
        if (event != RawSocketEvent.read) return;
        final packet = socket.receive();
        if (packet == null || budget <= 0) return;
        if (--budget == 0) socket.readEventsEnabled = false;
        if (packet.port != _port) return;
        receive(packet.data, packet.address);
      },
      onError: (_) => failed(DiscoveryFailure.socket),
      onDone: () {
        if (_socket == socket) failed(DiscoveryFailure.socket);
      },
    );
    var checking = false;
    _watch = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (_socket != socket) return;
      budget = 64;
      socket.readEventsEnabled = true;
      if (checking) return;
      checking = true;
      try {
        final current = await local.interface();
        if (_socket == socket && current?.index != nic.index) {
          failed(DiscoveryFailure.networkChanged);
        }
      } catch (_) {
        if (_socket == socket) failed(DiscoveryFailure.unavailable);
      } finally {
        checking = false;
      }
    });
  }

  @override
  void send(Uint8List bytes) {
    final socket = _socket;
    if (socket == null) throw DiscoveryFailure.socket;
    // Windows can still be sending the previous datagram. Retain at most
    // one hint until the socket is writable. Zero is not a fatal error.
    final count = socket.send(bytes, _group, _port);
    if (count == 0) {
      _deferred++;
      _pending = bytes;
      socket.writeEventsEnabled = true;
    } else if (count != bytes.length) {
      throw DiscoveryFailure.socket;
    }
  }

  @override
  Future<void> close() async {
    _watch?.cancel();
    final socket = _socket;
    _socket = null;
    _pending = null;
    socket?.close();
    if (_held) {
      _held = false;
      await multicast!(false);
    }
  }
}
