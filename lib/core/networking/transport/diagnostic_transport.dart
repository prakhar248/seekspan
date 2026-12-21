import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../security/identity/identity.dart';
import '../endpoint.dart';
import '../protocol/diagnostic_http.dart';
import '../protocol/search_message.dart';
import '../protocol/retrieval.dart';

part 'peer_transport.dart';
part 'file_transport.dart';

enum TransportFailure implements Exception {
  closed,
  busy,
  scope,
  timeout,
  authentication,
  disconnected,
  protocol,
}

typedef PingTiming = ({Duration tcp, Duration tls, Duration roundTrip});

/// Only the isolated harness provisions the remote DER bytes. The address
/// limits exposure and never participates in cryptographic authentication.
class DiagnosticTransport {
  DiagnosticTransport(
    this.local,
    this.remote,
    this._certificate,
    Uint8List expectedDer, {
    this.deadline = const Duration(seconds: 3),
  }) : _pin = Uint8List.fromList(expectedDer) {
    if (!local.permits(remote.address)) throw TransportFailure.scope;
    if (_pin.isEmpty || _pin.length > 2048 || _equal(_pin, _certificate.der)) {
      throw TransportFailure.authentication;
    }
  }

  final LanEndpoint local, remote;
  final DiagnosticCertificate _certificate;
  final Uint8List _pin;
  final Duration deadline;
  static const maxIncoming = 4, maxOutgoing = 2;
  final _active = <_Connection>{};
  RawServerSocket? _server;
  Timer? _watch;
  bool _checking = false;
  Future<void>? _starting, _closing;
  int get incoming => _active.where((c) => c.server).length;
  int get outgoing => _active.length - incoming;
  bool get closed => _closing != null;
  int _accepted = 0;
  int get completedRequests => _accepted;

  Future<void> listen() {
    if (closed) throw TransportFailure.closed;
    return _starting ??= _listen();
  }

  Future<void> _listen() async {
    final nic = await local.interface();
    if (nic == null || closed) throw TransportFailure.scope;
    final server = await RawServerSocket.bind(
      local.address,
      local.port,
      backlog: maxIncoming,
    );
    if (closed) {
      await server.close();
      throw TransportFailure.closed;
    }
    _server = server;
    server.listen(
      (socket) {
        if (closed ||
            incoming >= maxIncoming ||
            socket.remoteAddress != remote.address) {
          socket.close();
          return;
        }
        final connection = _Connection(socket);
        _active.add(connection);
        unawaited(_serve(connection));
      },
      onError: (_) => unawaited(close()),
      onDone: () => unawaited(close()),
    );
    _watch = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (_checking) return;
      _checking = true;
      try {
        if ((await local.interface())?.index != nic.index) await close();
      } catch (_) {
        await close();
      } finally {
        _checking = false;
      }
    });
  }

  Future<void> _serve(_Connection c) async {
    try {
      final socket = await _authenticate(c);
      await c.bound(_exchange(socket, null), deadline);
      _accepted++;
    } catch (_) {
      // Never return application errors on a failed handshake or log peer input.
    } finally {
      c.finish();
      _active.remove(c);
    }
  }

  Future<PingTiming> ping() async {
    if (closed) throw TransportFailure.closed;
    if (outgoing >= maxOutgoing) throw TransportFailure.busy;
    final c = _Connection(null);
    _active.add(c);
    final clock = Stopwatch()..start();
    try {
      await c.bound(c.connect(local, remote), deadline);
      final tcp = clock.elapsed;
      final socket = await _authenticate(c);
      final ready = clock.elapsed;
      await c.bound(_exchange(socket, requestId()), deadline);
      return (tcp: tcp, tls: ready - tcp, roundTrip: clock.elapsed - ready);
    } on TransportFailure {
      rethrow;
    } on ProtocolFailure {
      throw TransportFailure.protocol;
    } on TlsException {
      throw TransportFailure.authentication;
    } catch (_) {
      throw TransportFailure.disconnected;
    } finally {
      c.finish();
      _active.remove(c);
    }
  }

  Future<RawSecureSocket> _authenticate(_Connection c) => c.authenticate(
    [_pin],
    _certificate.install,
    DiagnosticCertificate.host,
    deadline,
  );

  // Each write fits in one empty TLS plaintext buffer. Fail on a short
  // write instead of accumulating pending writes behind a stalled reader.
  Future<void> _exchange(RawSecureSocket socket, String? id) async {
    final frame = id == null
        ? DiagnosticHttp.request()
        : DiagnosticHttp.response(id);
    void send(Uint8List data) {
      if (socket.write(data) != data.length) {
        throw TransportFailure.disconnected;
      }
    }

    if (id != null) send(DiagnosticHttp.ping(id));
    await for (final event in socket) {
      if (event == RawSocketEvent.readClosed ||
          event == RawSocketEvent.closed) {
        break;
      }
      if (event != RawSocketEvent.read) continue;
      final chunk = socket.read(
        DiagnosticHttp.maxHeaders + DiagnosticHttp.maxBody + 1,
      );
      if (chunk == null) continue;
      try {
        if (!frame.add(chunk)) continue;
      } on ProtocolFailure catch (e) {
        if (id == null) {
          send(frame.error(e));
          await socket.close();
        }
        rethrow;
      }
      if (id == null) send(frame.pong());
      await socket.close();
      return;
    }
    throw TransportFailure.disconnected;
  }

  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _watch?.cancel();
    final active = _active.toList();
    for (final c in active) {
      c.cancel();
    }
    await _server?.close();
    try {
      await _starting;
    } catch (_) {
      /* already failed to start */
    }
    await Future.wait(active.map((c) => c.done.future));
  }
}

/// Retain the underlying TCP handle through TLS negotiation so that a
/// deadline or shutdown actually interrupts a silent peer.
class _Connection {
  _Connection(this.raw) : server = raw != null;
  final bool server;
  RawSocket? raw;
  RawSecureSocket? secure;
  ConnectionTask<RawSocket>? task;
  final done = Completer<void>();
  final _stop = Completer<void>();
  bool get cancelled => _stop.isCompleted;
  TransportFailure? stopReason;
  Timer? _idle;
  void arm(Duration limit) {
    _idle?.cancel();
    _idle = Timer(limit, () => cancel(TransportFailure.timeout));
  }

  Future<RawSecureSocket> authenticate(
    List<Uint8List> pins,
    void Function(SecurityContext) install,
    String host,
    Duration deadline,
  ) async {
    final c = this;
    final context = SecurityContext(withTrustedRoots: false)
      ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_3;
    for (final pin in pins) {
      context.setTrustedCertificatesBytes(pemBytes('CERTIFICATE', pin));
    }
    install(context);
    final handshake = c.server
        ? RawSecureSocket.secureServer(
            c.raw!,
            context,
            requestClientCertificate: true,
            requireClientCertificate: true,
          )
        : RawSecureSocket.secure(c.raw!, host: host, context: context);
    final socket = await c.bound(handshake, deadline);
    c.secure = socket;
    final cert = socket.peerCertificate;
    final now = DateTime.now();
    if (c.cancelled ||
        cert == null ||
        now.isBefore(cert.startValidity) ||
        !now.isBefore(cert.endValidity) ||
        !pins.any((pin) => _equal(cert.der, pin))) {
      throw TransportFailure.authentication;
    }
    return socket;
  }

  Future<void> connect(LanEndpoint local, LanEndpoint remote) async {
    final pending = await RawSocket.startConnect(
      remote.address,
      remote.port,
      sourceAddress: local.address,
    );
    task = pending;
    if (cancelled) pending.cancel();
    final socket = await pending.socket;
    if (cancelled) {
      await socket.close();
      throw TransportFailure.closed;
    }
    raw = socket;
  }

  Future<T> bound<T>(Future<T> operation, Duration deadline) =>
      Future.any([operation, _stop.future.then<T>((_) => throw stopReason!)])
          .timeout(
            deadline,
            onTimeout: () {
              cancel(TransportFailure.timeout);
              throw TransportFailure.timeout;
            },
          );

  void cancel([TransportFailure reason = TransportFailure.closed]) {
    if (cancelled) return;
    stopReason = reason;
    _idle?.cancel();
    _stop.complete();
    if (raw == null) task?.cancel();
    secure?.close();
    raw?.close();
  }

  void finish() {
    cancel();
    done.complete();
  }
}

bool _equal(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
