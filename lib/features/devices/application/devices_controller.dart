import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../core/networking/discovery/discovery.dart';
import '../../../core/networking/endpoint.dart';
import '../../../core/networking/protocol/diagnostic_http.dart';
import '../../../core/networking/public_exchange.dart';
import '../../../core/networking/protocol/search_message.dart';
import '../../../core/networking/protocol/retrieval.dart';
import '../../search/application/federated_search_coordinator.dart';
import '../../search/data/remote_search_handler.dart';
import '../../../core/networking/transport/diagnostic_transport.dart';
import '../../../core/security/credentials/platform_store.dart';
import '../../../core/security/identity/identity.dart';
import '../data/peer_registry.dart';
import '../../../core/networking/protocol/qr_invitation.dart';
import 'pairing_policy.dart';
import 'qr_pairing.dart';

typedef LocalNetwork = ({String name, LanEndpoint endpoint});

class DevicesController extends ChangeNotifier implements SearchNetwork {
  DevicesController(
    this._registry,
    this._identity, {
    DiscoveryLink? link,
    Duration Function()? elapsed,
  }) : discovery = DiscoveryService(
         link ??
             MdnsLink(
               multicast: (hold) => PlatformStore.channel.invokeMethod<void>(
                 hold ? 'acquire' : 'release',
               ),
             ),
       ) {
    policy = PairingPolicy(
      _registry,
      _notify,
      () => _transport?.invalidate(),
      elapsed: elapsed,
    );
    qr = QrPairing(policy, elapsed: elapsed);
  }
  final PeerRegistry _registry;
  final DeviceIdentityService _identity;
  final DiscoveryService discovery;
  late final PairingPolicy policy;
  late final QrPairing qr;
  PeerCertificate? _certificate;
  PeerTransport? _transport;
  PublicExchange? _exchange;
  Timer? _refresh;
  Future<void>? _starting, _stopping;
  final _retryClock = Stopwatch()..start();
  Duration _next = Duration.zero;
  bool _closed = false;
  int _generation = 0;
  bool _request = false;
  String? checking;
  PeerIssue? issue;
  LanEndpoint? get local => _transport?.local;
  PublicBundle? get publicIdentity => _certificate?.bundle;
  @override
  bool get enabled => local != null && !changing;
  bool get changing => _starting != null || _stopping != null;
  bool get exchanging => _exchange != null;
  bool get busy => _request || exchanging || qr.active || policy.saving;
  static const port = QrInvitation.port;

  Future<void> initialize() async {
    try {
      await policy.load();
    } catch (_) {
      issue = PeerIssue.storage;
    }
    _notify();
  }

  void _notify() {
    if (!_closed) notifyListeners();
  }

  static Future<List<LocalNetwork>> interfaces() async {
    final result = <LocalNetwork>[];
    for (final nic in await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    )) {
      for (final address in nic.addresses) {
        try {
          result.add((
            name: nic.name,
            endpoint: LanEndpoint.parse('${address.address}:$port'),
          ));
        } on FormatException {
          /* Exclude public, link-local and reserved addresses. */
        }
      }
    }
    return result;
  }

  Future<void> enable(LanEndpoint endpoint, {bool renew = false}) async {
    if (_closed || changing || enabled || !policy.available) return;
    issue = null;
    final generation = ++_generation;
    _starting = _start(endpoint, generation, renew);
    _notify();
    try {
      await _starting;
    } catch (e) {
      if (generation == _generation) {
        issue = _error(e);
        unawaited(disable());
      }
    } finally {
      _starting = null;
      _notify();
    }
  }

  Future<void> _start(LanEndpoint endpoint, int generation, bool renew) async {
    final cert = await _registry.openLocal(_identity, renew: renew);
    if (generation != _generation) {
      cert.dispose();
      return;
    }
    _certificate = cert;
    policy.activate(cert.bundle);
    final transport = _transport = PeerTransport(endpoint, cert, qr, () {
      if (generation != _generation) return;
      issue = PeerIssue.networkLost;
      unawaited(disable());
    });
    transport.onSearch = searchHandler?.handle;
    transport.onRetrieve = retrievalHandler;
    await transport.listen();
    if (generation != _generation) return;
    try {
      await discovery.start(endpoint);
    } on DiscoveryFailure {
      /* Manual unicast remains available without multicast. */
    }
    if (generation != _generation) return;
    _refresh = Timer.periodic(const Duration(seconds: 1), (_) {
      qr.expire();
      policy.expire();
      _notify();
    });
  }

  Future<void> disable() => _stopping ??= _stop().whenComplete(() {
    _stopping = null;
    _notify();
  });
  Future<void> _stop() async {
    _generation++;
    _verified.clear();
    searchHandler?.clear();
    _refresh?.cancel();
    _exchange?.close();
    _exchange = null;
    _request = false;
    checking = null;
    // Mark the local shutdown before policy teardown invalidates sockets.
    final transport = _transport;
    _transport = null;
    qr.cancel();
    policy.deactivate();
    final stopped = Future.wait([
      discovery.stop(),
      if (transport != null) transport.close(),
    ]);
    _notify();
    try {
      await _starting;
    } catch (_) {
      /* start owner reports the error */
    }
    await stopped;
    _certificate?.dispose();
    _certificate = null;
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (!enabled || busy || _closed) return;
    if (_retryClock.elapsed < _next) {
      issue = PeerIssue.busy;
      _notify();
      return;
    }
    _next = _retryClock.elapsed + const Duration(seconds: 1);
    final generation = _generation;
    issue = null;
    _request = true;
    _notify();
    try {
      await operation();
    } catch (e) {
      if (generation == _generation) issue = _error(e);
    } finally {
      if (generation == _generation) {
        _request = false;
        checking = null;
        _notify();
      }
    }
  }

  Future<void> presentQr() async {
    if (!enabled || _closed || exchanging || _request) return;
    issue = null;
    try {
      await qr.present(Platform.localHostname, _transport!, publicIdentity!);
    } catch (_) {
      issue = PeerIssue.unavailable;
      _notify();
    }
  }

  Future<void> scanQr(String text, String model) async {
    if (!enabled || _closed || busy) return;
    issue = null;
    await qr.scan(text, model, _transport!, publicIdentity!);
  }

  void leaveQr() {
    qr.cancel();
    if (policy.attempt?.window != null) policy.cancel();
  }

  Future<void> exchange(LanEndpoint remote) => _run(() async {
    if (policy.attempt != null || !local!.permits(remote.address)) {
      throw PeerIssue.scope;
    }
    final offer = (attempt: requestId(), bundle: publicIdentity!);
    final exchange = _exchange = PublicExchange(local!, remote, offer);
    policy.outcome = null;
    _notify();
    try {
      final received = await exchange.run();
      if (_exchange == exchange) policy.begin(offer, received, remote);
    } catch (_) {
      if (_exchange == exchange) rethrow;
    } finally {
      if (_exchange == exchange) _exchange = null;
    }
  });

  void approve(PairingAttempt attempt, {required bool comparedAllDigits}) {
    issue = null;
    try {
      policy.approve(attempt, comparedAllDigits: comparedAllDigits);
    } catch (e) {
      issue = _error(e);
    }
    _notify();
  }

  Future<void> confirm(PairingAttempt attempt) =>
      _run(() => policy.confirm(attempt, _transport!));

  void cancel({bool reject = false}) {
    issue = null;
    qr.cancel();
    final a = policy.attempt;
    final transport = _transport;
    if (exchanging) {
      _exchange?.close();
      _exchange = null;
      policy.outcome = PairState.cancelled;
    }
    if (reject &&
        a != null &&
        a.state == PairState.approved &&
        transport != null &&
        !_request) {
      // Only send a negative decision to an independently verified pin.
      // Stop accepting confirmations before attempting this delivery.
      unawaited(policy.decline(a, transport));
      return;
    }
    policy.cancel(reject ? PairState.rejected : PairState.cancelled);
    _notify();
  }

  Future<void> ping(String id, LanEndpoint remote) => _run(() async {
    final pin = policy.trustedPin(id);
    if (pin == null) throw PeerIssue.revoked;
    policy.clearRecent(id);
    checking = id;
    _notify();
    await _transport!.send(remote, pin);
    if (enabled && policy.trustedPin(id) == pin) _verified[id] = remote;
  });

  RemoteSearchHandler? searchHandler;
  RetrievalHandler? retrievalHandler;

  Future<void> fetchFile(
    String peer,
    String id,
    FileRequest request,
    SearchCancellation cancel,
    FileReceiver receiver,
  ) async {
    final transport = _transport,
        pin = policy.trustedPin(peer),
        endpoint = _verified[peer];
    if (!enabled || transport == null || pin == null || endpoint == null) {
      throw FileFailure.interrupted;
    }
    await transport.retrieve(endpoint, pin, id, request, cancel, receiver);
    if (!enabled || transport != _transport || pin != policy.trustedPin(peer)) {
      throw FileFailure.interrupted;
    }
  }

  final _verified = <String, LanEndpoint>{};

  @override
  Map<String, String> get searchPeers => {
    for (final p in policy.peers)
      if (policy.current(p)) p.id: p.displayName,
  };

  @override
  Future<SearchReply> requestPage(
    String id,
    SearchRequest request,
    SearchCancellation cancel,
  ) async {
    final transport = _transport;
    final pin = policy.trustedPin(id);
    if (!enabled || transport == null || pin == null) {
      throw TransportFailure.closed;
    }
    final candidates = <String, LanEndpoint>{};
    void consider(LanEndpoint endpoint) {
      if (transport.local.permits(endpoint.address)) {
        candidates['${endpoint.address.address}:${endpoint.port}'] = endpoint;
      }
    }

    if (_verified[id] case final last?) consider(last);
    for (final record in discovery.observations) {
      if (record.version == 1) consider(record.endpoint);
    }
    var failure = TransportFailure.disconnected;
    for (final endpoint in candidates.values.take(3)) {
      if (cancel.cancelled ||
          !enabled ||
          _transport != transport ||
          policy.trustedPin(id) != pin) {
        throw TransportFailure.closed;
      }
      try {
        final reply = await transport.search(endpoint, pin, request, cancel);
        if (cancel.cancelled ||
            _transport != transport ||
            !enabled ||
            policy.trustedPin(id) != pin) {
          throw TransportFailure.closed;
        }
        _verified[id] = endpoint;
        return reply;
      } on TransportFailure catch (e) {
        if (e != TransportFailure.disconnected &&
            e != TransportFailure.authentication &&
            e != TransportFailure.timeout) {
          rethrow;
        }
        failure = e;
      }
    }
    throw failure;
  }

  Future<void> revoke(String id) async {
    _verified.remove(id);
    searchHandler?.clear();
    issue = null;
    qr.cancel();
    _exchange?.close();
    _exchange = null;
    try {
      await policy.revoke(id);
    } catch (_) {
      issue = PeerIssue.storage;
    }
    _notify();
  }

  PeerIssue _error(Object e) => switch (e) {
    PeerIssue() => e,
    IdentityFailure() => PeerIssue.identity,
    BundleFailure.expired =>
      _certificate == null ? PeerIssue.localExpired : PeerIssue.invalid,
    BundleFailure.changed => PeerIssue.changed,
    BundleFailure() => PeerIssue.invalid,
    TimeoutException() || TransportFailure.timeout => PeerIssue.timeout,
    TransportFailure.authentication => PeerIssue.authentication,
    FormatException() || TransportFailure.scope => PeerIssue.scope,
    _ => PeerIssue.unavailable,
  };

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await disable();
    await policy.drain();
    dispose();
  }
}
