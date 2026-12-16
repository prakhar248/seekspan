import 'dart:async';
import 'dart:io';

import '../../../core/networking/endpoint.dart';
import '../../../core/networking/protocol/diagnostic_http.dart';
import '../../../core/networking/public_exchange.dart';
import '../../../core/networking/transport/diagnostic_transport.dart';
import '../../../core/security/identity/identity.dart';
import '../data/peer_registry.dart';

enum PairState {
  verifying,
  approved,
  confirming,
  unresolved,
  committing,
  paired,
  rejected,
  cancelled,
  expired,
  storageError,
}

enum PeerIssue implements Exception {
  alreadyPaired,
  full,
  storage,
  mismatch,
  pending,
  changed,
  busy,
  scope,
  timeout,
  unavailable,
  authentication,
  localExpired,
  identity,
  invalid,
  networkLost,
  revoked,
}

/// QR approval shares the original optical deadline through final submission.
final class PairWindow {
  PairWindow(this.host, this.name, this.remaining);
  final bool host;
  final String name;
  final Duration Function() remaining;
}

final class PairingAttempt {
  PairingAttempt(
    this.local,
    this.remote,
    this.endpoint,
    this.started,
    this.window,
  ) : pin = PeerPin(remote.bundle, trusted: false);
  final PublicOffer local, remote;
  final PeerPin pin;
  final LanEndpoint endpoint;
  final Duration started;
  final PairWindow? window;
  PairState _state = PairState.verifying;
  PairState get state => _state;
  PairMessage message(PairAction action) => PairMessage(
    action,
    local.bundle.id,
    remote.bundle.id,
    local.attempt,
    remote.attempt,
  );
}

/// Sole writer of trust decisions. The exclusive database worker never shares
/// a connection with the UI. Object identity binds TLS admission to one attempt.
final class PairingPolicy implements PeerPolicy {
  PairingPolicy(
    this._registry,
    this.changed,
    this.invalidate, {
    Duration Function()? elapsed,
  }) : _elapsed = elapsed ?? _clock();
  static Duration Function() _clock() {
    final clock = Stopwatch()..start();
    return () => clock.elapsed;
  }

  final PeerRegistry _registry;
  final void Function() changed, invalidate;
  final Duration Function() _elapsed;
  static const lifetime = Duration(minutes: 5);
  final _peers = <String, TrustedPeer>{};
  final _pins = <String, PeerPin>{};
  final _seen = <String, Duration>{};
  final _revoking = <String, Future<void>>{};
  final _blocked = <String>{};
  Iterable<TrustedPeer> get peers => _peers.values;
  bool blocked(String id) => _blocked.contains(id);
  bool revoking(String id) => _revoking.containsKey(id);
  bool recent(String id) =>
      _seen.containsKey(id) &&
      _elapsed() - _seen[id]! < const Duration(seconds: 15);
  PairingAttempt? _attempt;
  PairingAttempt? get attempt => _attempt;
  PairState? outcome;
  PublicBundle? _local;
  Future<void>? _writing;
  bool ready = false;
  bool get saving => _writing != null;
  bool get available => ready && _registry.isOpen && _blocked.isEmpty;

  Future<void> load() async {
    final rows = await _registry.load();
    _peers.clear();
    _pins.clear();
    for (final p in rows) {
      _peers[p.id] = p;
      _pins[p.id] = PeerPin(p.bundle, trusted: true);
    }
    ready = true;
  }

  void activate(PublicBundle local) {
    if (!available || saving) throw PeerIssue.storage;
    if (_peers.values.any((peer) => peer.localId != local.id)) {
      throw PeerIssue.identity;
    }
    _local = local;
  }

  void deactivate() {
    _local = null;
    _seen.clear();
    cancel();
    invalidate();
  }

  Future<void> drain() async {
    await _writing;
    await Future.wait(_revoking.values);
  }

  void begin(
    PublicOffer local,
    PublicOffer remote,
    LanEndpoint endpoint, {
    PairWindow? window,
  }) {
    if (!available || saving || _attempt != null || local.bundle != _local) {
      throw PeerIssue.busy;
    }
    if (remote.bundle.id == local.bundle.id ||
        local.attempt == remote.attempt ||
        !DiagnosticHttp.uuid.hasMatch(local.attempt) ||
        !DiagnosticHttp.uuid.hasMatch(remote.attempt) ||
        !remote.bundle.validAt(DateTime.now())) {
      throw PeerIssue.invalid;
    }
    final existing = _peers[remote.bundle.id];
    if (existing != null) {
      throw existing.bundle.certificateId == remote.bundle.certificateId
          ? PeerIssue.alreadyPaired
          : PeerIssue.changed;
    }
    if (_peers.length >= PeerRegistry.capacity) throw PeerIssue.full;
    outcome = null;
    _attempt = PairingAttempt(local, remote, endpoint, _elapsed(), window);
    changed();
  }

  bool _live(PairingAttempt a) =>
      identical(a, _attempt) &&
      _local == a.local.bundle &&
      _elapsed() - a.started < lifetime &&
      (a.window == null || a.window!.remaining() > Duration.zero) &&
      a.remote.bundle.validAt(DateTime.now()) &&
      a.local.bundle.validAt(DateTime.now()) &&
      available;

  void expire() {
    final a = _attempt;
    if (a != null && !_live(a) && !saving) cancel(PairState.expired);
  }

  void approve(PairingAttempt a, {required bool comparedAllDigits}) {
    if (!_live(a) || a.state != PairState.verifying || !comparedAllDigits) {
      throw PeerIssue.mismatch;
    }
    a._state = PairState.approved;
    changed();
  }

  Future<void> decline(PairingAttempt a, PeerTransport transport) async {
    if (a.state != PairState.approved || !_live(a)) return;
    a._state = PairState.rejected;
    invalidate();
    changed();
    try {
      await transport.send(
        a.endpoint,
        a.pin,
        message: a.message(PairAction.reject),
      );
    } catch (_) {
      /* local rejection stands even if the peer is gone */
    } finally {
      if (_attempt == a) cancel(PairState.rejected);
    }
  }

  void cancel([PairState reason = PairState.cancelled]) {
    if (_attempt == null || saving) return;
    _attempt = null;
    outcome = reason;
    invalidate();
    changed();
  }

  @override
  List<PeerPin> pinsFor(InternetAddress source) {
    final local = _local, a = _attempt;
    final now = DateTime.now();
    if (local == null || !local.validAt(now) || !available) return [];
    return [
      for (final p in _pins.values)
        if (p.bundle.validAt(now)) p,
      if (a != null &&
          _live(a) &&
          a.endpoint.address == source &&
          a.state != PairState.verifying &&
          a.state != PairState.committing)
        a.pin,
    ];
  }

  void clearRecent(String id) => _seen.remove(id);

  bool current(TrustedPeer peer) =>
      available &&
      identical(_peers[peer.id], peer) &&
      _pins.containsKey(peer.id) &&
      peer.bundle.validAt(DateTime.now());

  TrustedPeer? resolve(AuthenticatedPeer connection) {
    final pin = connection.pin;
    final peer = _peers[pin.bundle.id];
    if (peer == null ||
        !connection.live ||
        !current(peer) ||
        !identical(_pins[peer.id], pin) ||
        _local?.id != peer.localId ||
        !_local!.validAt(DateTime.now())) {
      return null;
    }
    return peer;
  }

  PeerPin? trustedPin(String id) => _pins[id];
  @override
  void authenticated(PeerPin pin) {
    if (_pins[pin.bundle.id] != pin || !available || _local == null) {
      throw PeerIssue.revoked;
    }
    _seen[pin.bundle.id] = _elapsed();
    changed();
  }

  @override
  Future<PairAction> receive(PeerPin pin, PairMessage message) async {
    if (!available ||
        _local?.id != message.to ||
        pin.bundle.id != message.from) {
      throw PeerIssue.mismatch;
    }
    if (pin.trusted) {
      final p = _peers[pin.bundle.id];
      return _pins[pin.bundle.id] == pin &&
              p != null &&
              p.acknowledges(message, DateTime.now())
          ? PairAction.committed
          : PairAction.rejected;
    }
    final a = _attempt;
    if (a == null ||
        !_live(a) ||
        a.pin != pin ||
        a.state == PairState.verifying ||
        a.state == PairState.rejected ||
        a.local.attempt != message.receiver ||
        a.remote.attempt != message.sender) {
      return PairAction.rejected;
    }
    if (message.action == PairAction.reject) {
      if (!saving) cancel(PairState.rejected);
      return PairAction.rejected;
    }
    if (message.action != PairAction.confirm || a.window?.host == false) {
      return PairAction.rejected;
    }
    await _commit(a);
    if (outcome != PairState.paired) throw PeerIssue.storage;
    return PairAction.committed;
  }

  Future<void> confirm(PairingAttempt a, PeerTransport transport) async {
    if (!_live(a) ||
        a.window?.host == true ||
        ![PairState.approved, PairState.unresolved].contains(a.state)) {
      throw PeerIssue.pending;
    }
    a._state = PairState.confirming;
    changed();
    try {
      final answer = await transport.send(
        a.endpoint,
        a.pin,
        message: a.message(PairAction.confirm),
      );
      if (!_live(a) || saving) return;
      if (answer == PairAction.committed) {
        await _commit(a);
      } else if (answer == PairAction.rejected) {
        cancel(PairState.rejected);
      } else {
        throw PeerIssue.pending;
      }
    } catch (_) {
      if (_live(a) && !saving) {
        a._state = PairState.unresolved;
        changed();
        rethrow;
      }
    }
  }

  Future<void> _commit(PairingAttempt a) async {
    if (!_live(a)) throw PeerIssue.pending;
    if (_writing != null) return _writing!;
    // No await between the final check, closing cancellation and submission.
    a._state = PairState.committing;
    _writing = _persist(a);
    changed();
    await _writing;
  }

  Future<void> _persist(PairingAttempt a) async {
    final peer = TrustedPeer(
      a.remote.bundle,
      a.local.bundle.id,
      a.local.attempt,
      a.remote.attempt,
      DateTime.now().toUtc(),
    );
    try {
      await _registry.recordApproval(peer);
      _peers[peer.id] = peer;
      _pins[peer.id] = PeerPin(peer.bundle, trusted: true);
      outcome = PairState.paired;
    } catch (_) {
      // A worker failure may lose the reply after COMMIT. Never authorize
      // from an ambiguous acknowledgement. A restart reads durable truth.
      ready = false;
      invalidate();
      outcome = PairState.storageError;
    } finally {
      _attempt = null;
      _writing = null;
      changed();
    }
  }

  Future<void> revoke(String id) {
    if (!_peers.containsKey(id)) return Future.value();
    return _revoking.putIfAbsent(id, () => _withdraw(id));
  }

  Future<void> _withdraw(String id) async {
    // Synchronously fence access before the first await, including in-flight
    // handshakes. Keep the fence if storage fails and expose a local retry.
    _blocked.add(id);
    _pins.remove(id);
    _seen.remove(id);
    invalidate();
    cancel();
    changed();
    try {
      await _registry.revoke(id);
      _blocked.remove(id);
      _peers.remove(id);
      outcome = null;
    } finally {
      _revoking.remove(id);
      changed();
    }
  }
}
