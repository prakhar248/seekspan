import 'dart:io';

import '../../../core/networking/endpoint.dart';
import '../../../core/networking/protocol/diagnostic_http.dart';
import '../../../core/networking/protocol/qr_fields.dart';
import '../../../core/networking/protocol/qr_invitation.dart';
import '../../../core/networking/public_exchange.dart';
import '../../../core/networking/qr_exchange.dart';
import '../../../core/networking/transport/diagnostic_transport.dart';
import '../../../core/security/identity/identity.dart';
import 'pairing_policy.dart';

/// Neither wall-clock rollback nor a late scan grants a new five minutes.
final class QrDeadline {
  QrDeadline(this.expires, this.now, this.elapsed, {Duration? issuedAt}) {
    // Never derive an unbounded elapsed budget from a second wall sample.
    final start = issuedAt ?? elapsed();
    final left = expires.difference(now());
    _end =
        start + (left < QrInvitation.lifetime ? left : QrInvitation.lifetime);
  }
  final DateTime expires;
  final DateTime Function() now;
  final Duration Function() elapsed;
  late final Duration _end;
  bool _expired = false;
  Duration remaining() {
    if (_expired) return Duration.zero;
    final wall = expires.difference(now()), running = _end - elapsed();
    if (wall <= Duration.zero || running <= Duration.zero) {
      // Admission checks may observe expiry before the cleanup timer fires.
      _expired = true;
      return Duration.zero;
    }
    return wall < running ? wall : running;
  }
}

final class _Candidate {
  _Candidate(this.local, this.remote, this.address, this.until)
    : pin = PeerPin.bootstrap(remote.bundle);
  final PublicOffer local, remote;
  final LanEndpoint address;
  final Duration until;
  final PeerPin pin;
}

final class _Session {
  _Session(this.invitation, this.deadline, this.host, LanEndpoint local)
    : cards = QrExchange(local);
  final QrInvitation invitation;
  final QrDeadline deadline;
  final bool host;
  final QrExchange cards;
  final candidates = <_Candidate>[];
  int attempts = 4;
  bool ready = false;
  void close() {
    invitation.destroy();
    cards.close();
    candidates.clear();
  }
}

/// A provisional pin can process one QR claim only. All trust decisions,
/// verification and durable recovery still belong to PairingPolicy.
final class QrPairing implements PeerPolicy {
  QrPairing(
    this.policy, {
    Duration Function()? elapsed,
    DateTime Function()? now,
  }) : _elapsed = elapsed ?? _clock(),
       _now = now ?? DateTime.now;
  static Duration Function() _clock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  final PairingPolicy policy;
  final DateTime Function() _now;
  final Duration Function() _elapsed;
  _Session? _session;
  QrFailure? failure;
  bool get active => _session != null;
  QrInvitation? get displayed {
    final s = _session;
    return s != null && s.host && s.ready && _live(s) ? s.invitation : null;
  }

  Duration? get remaining =>
      _session?.deadline.remaining() ?? policy.attempt?.window?.remaining();
  bool _live(_Session s) =>
      _session == s &&
      policy.available &&
      s.deadline.remaining() > Duration.zero &&
      policy.attempt == null;

  _Session _start(
    QrInvitation invitation,
    bool host,
    LanEndpoint local, {
    Duration? issuedAt,
  }) {
    failure = null;
    policy.outcome = null;
    final s = _session = _Session(
      invitation,
      QrDeadline(invitation.expires, _now, _elapsed, issuedAt: issuedAt),
      host,
      local,
    );
    policy.changed();
    return s;
  }

  Future<void> present(
    String name,
    PeerTransport transport,
    PublicBundle identity,
  ) async {
    if (policy.attempt != null || policy.saving || !policy.available) return;
    cancel();
    final endpoint = transport.local;
    final issuedAt = _elapsed();
    final s = _start(
      QrInvitation.create(name, endpoint, identity, _now()),
      true,
      endpoint,
      issuedAt: issuedAt,
    );
    try {
      await s.cards.host(
        s.invitation.session,
        identity,
        (address, offer) => _admit(s, identity, address, offer),
        () => _fail(s, QrFailure.exhausted),
      );
      if (_live(s)) {
        s.ready = true;
        policy.changed();
      }
    } catch (_) {
      _fail(s, QrFailure.unavailable);
    }
  }

  String? _admit(
    _Session s,
    PublicBundle identity,
    LanEndpoint address,
    PublicOffer offer,
  ) {
    if (!_live(s) || policy.trustedPin(offer.bundle.id) != null) return null;
    final elapsed = _elapsed();
    s.candidates.removeWhere((c) => elapsed >= c.until);
    for (final c in s.candidates) {
      if (c.address.address == address.address ||
          c.remote.bundle.id == offer.bundle.id) {
        return c.address.address == address.address &&
                c.remote.bundle.certificateId == offer.bundle.certificateId &&
                c.remote.attempt == offer.attempt
            ? c.local.attempt
            : null;
      }
    }
    if (s.candidates.length >= 2) return null;
    final local = (attempt: requestId(), bundle: identity);
    s.candidates.add(
      _Candidate(local, offer, address, elapsed + const Duration(seconds: 12)),
    );
    return local.attempt;
  }

  Future<void> scan(
    String text,
    String name,
    PeerTransport transport,
    PublicBundle identity,
  ) async {
    if (active || policy.attempt != null || policy.saving) return;
    policy.outcome = null;
    try {
      final invitation = QrInvitation.decode(text, transport.local, _now());
      await connect(invitation, name, transport, identity);
    } on QrFailure catch (e) {
      failure = e;
      policy.changed();
    }
  }

  Future<void> connect(
    QrInvitation invitation,
    String name,
    PeerTransport transport,
    PublicBundle identity,
  ) async {
    if (active || policy.attempt != null || policy.saving) return;
    final s = _start(invitation, false, transport.local);
    try {
      if (!_live(s)) throw QrFailure.expired;
      if (identity.id == invitation.id) throw QrFailure.identity;
      if (policy.trustedPin(invitation.id) != null) throw QrFailure.duplicate;
      final endpoint = invitation.endpoint;
      final phone = (attempt: requestId(), bundle: identity);
      final host = await s.cards.request(invitation.session, endpoint, phone);
      if (!_live(s)) throw QrFailure.expired;
      invitation.requireHost(host.bundle);
      final candidate = _Candidate(
        phone,
        host,
        endpoint,
        _elapsed() + const Duration(seconds: 12),
      );
      s.candidates.add(candidate);
      final answer = await transport.send(
        endpoint,
        candidate.pin,
        claim: () =>
            invitation.claim(phone, host, deviceLabel(name, 'Android')),
      );
      if (answer != PairAction.claimed) throw QrFailure.identity;
      _consume(s, candidate, invitation.name);
    } catch (e) {
      _fail(s, e is QrFailure ? e : QrFailure.unavailable);
    }
  }

  void _consume(_Session s, _Candidate c, String label) {
    if (!_live(s)) throw QrFailure.expired;
    // Synchronous compare-and-consume. Every competing snapshot loses its
    // pin before the verification UI can notify a listener or yield.
    final window = PairWindow(s.host, label, s.deadline.remaining);
    _session = null;
    s.close();
    try {
      policy.begin(c.local, c.remote, c.address, window: window);
    } catch (_) {
      failure = QrFailure.unavailable;
      policy.changed();
      rethrow;
    }
  }

  void _fail(_Session s, QrFailure error) {
    if (_session != s) return;
    failure = error;
    cancel();
  }

  void expire() {
    final s = _session;
    if (s != null && !_live(s)) _fail(s, QrFailure.expired);
  }

  void cancel() {
    final s = _session;
    if (s == null) return;
    _session = null;
    s.close();
    policy.invalidate();
    policy.changed();
  }

  @override
  List<PeerPin> pinsFor(InternetAddress source) {
    final pins = policy.pinsFor(source);
    final s = _session;
    if (s != null && _live(s)) {
      for (final c in s.candidates) {
        if (c.address.address == source &&
            _elapsed() < c.until &&
            c.remote.bundle.validAt(_now()) &&
            c.local.bundle.validAt(_now())) {
          pins.add(c.pin);
        }
      }
    }
    return pins;
  }

  @override
  Future<PairAction> receive(PeerPin pin, PairMessage message) async {
    if (!pin.provisional) return policy.receive(pin, message);
    final s = _session;
    if (s == null || !s.host || !_live(s)) return PairAction.rejected;
    final c = s.candidates.where((c) => c.pin == pin).firstOrNull;
    if (c == null || _elapsed() >= c.until) return PairAction.rejected;
    if (!s.invitation.verifies(message, c.remote, c.local)) {
      if (--s.attempts == 0) _fail(s, QrFailure.exhausted);
      return PairAction.rejected;
    }
    _consume(s, c, message.name!);
    return PairAction.claimed;
  }

  @override
  void authenticated(PeerPin pin) => policy.authenticated(pin);
}
