import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/core/networking/discovery/discovery.dart';
import 'package:seekspan/core/networking/endpoint.dart';
import 'package:seekspan/core/networking/protocol/diagnostic_http.dart';
import 'package:seekspan/core/networking/public_exchange.dart';
import 'package:seekspan/core/networking/transport/diagnostic_transport.dart';
import 'package:seekspan/core/security/identity/identity.dart';
import 'package:seekspan/features/devices/application/devices_controller.dart';
import 'package:seekspan/features/devices/application/pairing_policy.dart';
import 'package:seekspan/features/devices/data/peer_registry.dart';

import 'package:seekspan/core/networking/protocol/qr_invitation.dart';
import 'package:seekspan/core/networking/qr_exchange.dart';
import 'package:seekspan/features/devices/application/qr_pairing.dart';

import 'memory_store.dart';

Future<LanEndpoint> free() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final result = LanEndpoint.loopback(s.port);
  await s.close();
  return result;
}

class _Lab {
  _Lab(this.path);
  final String path;
  final identity = DeviceIdentityService(MemoryStore());
  late DatabaseService db;
  late PeerRegistry registry;
  late PairingPolicy policy;
  late QrPairing qr;
  late PeerCertificate cert;
  late PeerTransport transport;
  late LanEndpoint endpoint;
  Duration elapsed = Duration.zero;
  String get id => cert.bundle.id;
  PublicOffer get offer => (attempt: requestId(), bundle: cert.bundle);
  Future<void> open() async {
    db = await DatabaseService.open(databasePath: path);
    registry = PeerRegistry(db);
    cert = await registry.openLocal(identity);
    policy = PairingPolicy(
      registry,
      () {},
      () => transport.invalidate(),
      elapsed: () => elapsed,
    );
    await policy.load();
    policy.activate(cert.bundle);
    endpoint = await free();
    qr = QrPairing(policy, elapsed: () => elapsed);
    transport = PeerTransport(endpoint, cert, qr, () {});
    await transport.listen();
  }

  Future<void> close() async {
    qr.cancel();
    policy.deactivate();
    await transport.close();
    await policy.drain();
    cert.dispose();
    await db.close();
  }

  Future<void> restart() async {
    await close();
    await open();
  }

  void approve() => policy.approve(policy.attempt!, comparedAllDigits: true);
  Future<void> confirm() => policy.confirm(policy.attempt!, transport);
  Future<PairAction?> ping(_Lab other) =>
      transport.send(other.endpoint, policy.trustedPin(other.id)!);
}

class _Provisional implements PeerPolicy {
  _Provisional(this.pin);
  final PeerPin pin;
  @override
  List<PeerPin> pinsFor(InternetAddress source) => [pin];
  @override
  void authenticated(PeerPin pin) => fail('Provisional ping');
  @override
  Future<PairAction> receive(PeerPin pin, PairMessage message) async =>
      PairAction.rejected;
}

class _Link implements DiscoveryLink {
  int opens = 0, closes = 0;
  @override
  Future<void> open(
    LanEndpoint local,
    void Function(Uint8List, InternetAddress) receive,
    void Function(DiscoveryFailure) failed,
  ) async {
    opens++;
  }

  @override
  void send(Uint8List bytes) {}
  @override
  Future<void> close() async {
    closes++;
  }
}

void main() {
  late Directory dir;
  late _Lab a, b;
  Future<_Lab> create(String name) async {
    final lab = _Lab('${dir.path}/$name.db');
    await lab.open();
    addTearDown(lab.close);
    return lab;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pair-check-');
    addTearDown(() => dir.delete(recursive: true));
    a = await create('a');
    b = await create('b');
  });
  void begin(_Lab left, _Lab right) {
    final one = left.offer, two = right.offer;
    left.policy.begin(one, two, right.endpoint);
    right.policy.begin(two, one, left.endpoint);
  }

  Future<void> pair(_Lab left, _Lab right) async {
    begin(left, right);
    left.approve();
    right.approve();
    await left.confirm();
    expect(left.policy.trustedPin(right.id), isNotNull);
    expect(right.policy.trustedPin(left.id), isNotNull);
  }

  Future<SecureSocket> client(
    _Lab caller,
    _Lab server, {
    bool anonymous = false,
    SecurityContext? reuse,
  }) async {
    final context =
        reuse ??
        (SecurityContext(withTrustedRoots: false)
          ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_3
          ..setTrustedCertificatesBytes(
            pemBytes('CERTIFICATE', server.cert.bundle.der),
          ));
    if (!anonymous && reuse == null) caller.cert.install(context);
    final raw = await Socket.connect(
      server.endpoint.address,
      server.endpoint.port,
    );
    try {
      final s = await SecureSocket.secure(
        raw,
        host: PublicBundle.host,
        context: context,
      );
      addTearDown(s.destroy);
      return s;
    } catch (_) {
      raw.destroy();
      rethrow;
    }
  }

  Future<void> denied(Future<SecureSocket> connect) async {
    final id = requestId();
    try {
      final client = await connect;
      client.add(DiagnosticHttp.peerRequest(id, null));
      await client.flush();
      final reply = await client.first.timeout(const Duration(seconds: 4));
      fail('unexpected bytes: ${reply.length}');
    } on SocketException {
      return;
    } on TlsException {
      return;
    } on StateError {
      return;
    }
  }

  Future<QrInvitation> display() async {
    await a.qr.present('Windows', a.transport, a.cert.bundle);
    return a.qr.displayed ??
        fail(
          'Expected a live QR invitation after present (failure: ${a.qr.failure}, active: ${a.qr.active}).',
        );
  }

  test('QR substituted TLS host cannot trigger proof construction', () async {
    final wrong = await create('wrong');
    final invite = await display();
    final phone = b.offer;
    final host = await QrExchange(b.endpoint)
        .request(invite.session, a.endpoint, phone);
    final pin = PeerPin.bootstrap(wrong.cert.bundle);
    final transport = PeerTransport(
      b.endpoint,
      b.cert,
      _Provisional(pin),
      () {},
    );
    addTearDown(transport.close);
    var constructed = false;
    await expectLater(
      transport.send(
        a.endpoint,
        pin,
        claim: () {
          constructed = true;
          return invite.claim(phone, host, 'Android');
        },
      ),
      throwsA(isA<TransportFailure>()),
    );
    expect(constructed, isFalse);
    expect(a.policy.attempt, isNull);
    expect(a.policy.peers, isEmpty);
  });

  Future<void> claim() async {
    final invite = await display();
    await b.qr.connect(invite, 'OnePlus', b.transport, b.cert.bundle);
    expect(b.qr.failure, isNull);
    expect(a.policy.attempt?.window?.name, 'OnePlus');
    expect(b.policy.attempt?.window?.name, 'Windows');
    expect(a.policy.peers, isEmpty);
    expect(b.policy.peers, isEmpty);
    expect(a.qr.active || b.qr.active, isFalse);
    expect(invite.encode, throwsA(QrFailure.invalid));
  }

  test('QR public cards, exact mTLS claim, two approvals, restart, ping, revoke and fresh QR', () async {
    await claim();
    expect(a.qr.pinsFor(b.endpoint.address), isEmpty);
    expect(
      () => a.policy.approve(a.policy.attempt!, comparedAllDigits: false),
      throwsA(PeerIssue.mismatch),
    );
    b.approve();
    await expectLater(b.confirm(), throwsA(anything));
    expect(a.policy.peers, isEmpty);
    a.approve();
    await expectLater(a.confirm(), throwsA(PeerIssue.pending));
    await b.confirm();
    await a.ping(b);
    await b.ping(a);
    await a.restart();
    await b.restart();
    await b.ping(a);
    await a.ping(b);
    await b.qr.connect(await display(), 'Android', b.transport, b.cert.bundle);
    expect(b.qr.failure, QrFailure.duplicate);
    expect(b.policy.peers, hasLength(1));
    a.qr.cancel();
    await a.policy.revoke(b.id);
    await expectLater(b.ping(a), throwsA(anything));
    await b.policy.revoke(a.id);
    await claim();
    a.approve();
    b.approve();
    await b.confirm();
    await a.ping(b);
  });

  test('rapid QR refresh keeps just one exclusive live invitation', () async {
    var previous = await display();
    for (var n = 0; n < 40; n++) {
      final next = await display();
      expect(previous.encode, throwsA(QrFailure.invalid));
      expect(next.session, isNot(previous.session));
      previous = next;
    }
    await b.qr.connect(previous, 'Android', b.transport, b.cert.bundle);
    expect(a.policy.attempt?.state, PairState.verifying);
    expect(a.policy.peers, isEmpty);
  });

  test('QR presentation recovers when a busy UDP port is released', () async {
    final blocker = await RawDatagramSocket.bind(
      a.endpoint.address,
      a.endpoint.port,
      reuseAddress: false,
    );
    addTearDown(blocker.close);
    // Keep the port occupied through the initial bind, then release it on
    // the next event turn. Only the production exchange may retry.
    final pending = display();
    await Future<void>.delayed(Duration.zero, blocker.close);
    final invite = await pending;
    expect(a.qr.failure, isNull);
    expect(a.qr.displayed, same(invite));
    await b.qr.connect(invite, 'Android', b.transport, b.cert.bundle);
    expect(a.policy.attempt?.state, PairState.verifying);
    expect(a.policy.peers, isEmpty);
  });

  test('QR refresh fails closed while another socket owns the port', () async {
    final blocker = await RawDatagramSocket.bind(
      a.endpoint.address,
      a.endpoint.port,
      reuseAddress: false,
    );
    addTearDown(blocker.close);
    await a.qr.present('Windows', a.transport, a.cert.bundle);
    expect(a.qr.displayed, isNull);
    expect(a.qr.failure, QrFailure.unavailable);
    expect(a.qr.active, isFalse);
    expect(a.policy.attempt, isNull);
  });

  test('QR refresh, cancellation and restart destroy previous keys', () async {
    final old = await display();
    final next = await display();
    expect(next.session, isNot(old.session));
    expect(old.encode, throwsA(QrFailure.invalid));
    a.qr.cancel();
    expect(next.encode, throwsA(QrFailure.invalid));
    final fresh = await display();
    await a.restart();
    expect(a.qr.displayed, isNull);
    expect(fresh.encode, throwsA(QrFailure.invalid));
  });

  test(
    'QR refresh rejects a copied claim even with fresh attempt IDs',
    () async {
      final old = await display(), phone = b.offer;
      final first = await QrExchange(b.endpoint)
          .request(old.session, a.endpoint, phone);
      final stale = a.qr.pinsFor(b.endpoint.address).single;
      final saved = old.claim(phone, first, 'phone');
      final fresh = await display();
      final host = await QrExchange(b.endpoint)
          .request(fresh.session, a.endpoint, phone);
      final pin = a.qr.pinsFor(b.endpoint.address).single;
      expect(await a.qr.receive(stale, saved), PairAction.rejected);
      expect(await a.qr.receive(pin, saved), PairAction.rejected);
      final rewritten = PairMessage(
        PairAction.claim,
        saved.from,
        saved.to,
        phone.attempt,
        host.attempt,
        name: saved.name,
        proof: saved.proof,
      );
      expect(await a.qr.receive(pin, rewritten), PairAction.rejected);
      expect(a.policy.attempt, isNull);
      expect(
        await a.qr.receive(pin, fresh.claim(phone, host, 'phone')),
        PairAction.claimed,
      );
      expect(a.policy.attempt!.state, PairState.verifying);
      expect(a.policy.peers, isEmpty);
    },
  );

  test('QR late claim cannot extend host deadline while approved', () async {
    final invite = await display();
    a.elapsed = const Duration(minutes: 4, seconds: 59);
    await b.qr.connect(invite, 'Android', b.transport, b.cert.bundle);
    a.approve();
    b.approve();
    a.elapsed += const Duration(seconds: 1);
    await expectLater(b.confirm(), throwsA(anything));
    a.policy.expire();
    expect(a.policy.outcome, PairState.expired);
    expect(a.policy.peers, isEmpty);
    expect(b.policy.peers, isEmpty);
  });

  test('QR denial and cancelled confirmation do not establish trust', () async {
    await claim();
    a.policy.cancel(PairState.rejected);
    b.approve();
    await expectLater(b.confirm(), throwsA(anything));
    b.policy.cancel();
    expect(a.policy.peers, isEmpty);
    expect(b.policy.peers, isEmpty);
  });

  test(
    'QR provisional pin is address-scoped, denies ping and expires',
    () async {
      final invite = await display();
      await QrExchange(b.endpoint).request(invite.session, a.endpoint, b.offer);
      expect(a.qr.pinsFor(InternetAddress('10.1.1.1')), isEmpty);
      expect(a.qr.pinsFor(b.endpoint.address).single.provisional, isTrue);
      await denied(client(b, a));
      final stranger = await create('stranger');
      await denied(client(stranger, a));
      a.elapsed = const Duration(seconds: 12);
      expect(a.qr.pinsFor(b.endpoint.address), isEmpty);
      a.elapsed = QrInvitation.lifetime;
      a.qr.expire();
      expect(a.qr.failure, QrFailure.expired);
      expect(a.qr.active, isFalse);
    },
  );

  test('QR bad proof has a fixed budget and no effect on trust', () async {
    final invite = await display(), local = b.offer;
    final host = await QrExchange(b.endpoint)
        .request(invite.session, a.endpoint, local);
    final pin = a.qr.pinsFor(b.endpoint.address).single;
    final wrong = QrInvitation.create(
      'Windows',
      a.endpoint,
      a.cert.bundle,
      DateTime.now(),
    );
    final message = wrong.claim(local, host, 'phone');
    for (var i = 0; i < 4; i++) {
      expect(await a.qr.receive(pin, message), PairAction.rejected);
    }
    expect(a.qr.failure, QrFailure.exhausted);
    expect(a.qr.active, isFalse);
    expect(a.policy.attempt, isNull);
  });

  test(
    'QR claim has one winner, replay and stale pins fail even after cancel',
    () async {
      final invite = await display(), local = b.offer;
      final host = await QrExchange(b.endpoint)
          .request(invite.session, a.endpoint, local);
      final pin = a.qr.pinsFor(b.endpoint.address).single;
      final message = invite.claim(local, host, 'phone');
      final race = await Future.wait([
        a.qr.receive(pin, message),
        a.qr.receive(pin, message),
      ]);
      expect(race, [PairAction.claimed, PairAction.rejected]);
      expect(a.policy.attempt!.state, PairState.verifying);
      a.policy.cancel();
      await display();
      expect(await a.qr.receive(pin, message), PairAction.rejected);
      expect(a.policy.attempt, isNull);
    },
  );

  test('QR cancelled during public exchange fences the late reply', () async {
    final invite = await display();
    final pending = b.qr.connect(invite, 'Android', b.transport, b.cert.bundle);
    b.qr.cancel();
    await pending;
    expect(b.policy.attempt, isNull);
    expect(a.policy.attempt, isNull);
  });

  test('real public datagrams, mTLS approvals, both ping roles, reopen and new endpoints', () async {
    final one = a.offer, two = b.offer;
    final cards = await Future.wait([
      PublicExchange(a.endpoint, b.endpoint, one).run(),
      PublicExchange(b.endpoint, a.endpoint, two).run(),
    ]);
    a.policy.begin(one, cards.first, b.endpoint);
    b.policy.begin(two, cards.last, a.endpoint);
    expect(a.policy.peers, isEmpty);
    expect(a.policy.pinsFor(b.endpoint.address), isEmpty);
    a.approve();
    b.approve();
    await b.confirm();
    expect(a.policy.peers.single.id, b.id);
    expect(b.policy.peers.single.id, a.id);
    await a.ping(b);
    await b.ping(a);
    final certificate = a.cert.bundle.certificateId;
    await a.restart();
    await b.restart();
    expect(a.cert.bundle.certificateId, certificate);
    expect(a.policy.recent(b.id), isFalse);
    await b.ping(a);
    await a.ping(b);
    expect(a.policy.recent(b.id), isTrue);
    a.elapsed = const Duration(seconds: 16);
    expect(a.policy.recent(b.id), isFalse);
    expect(
      (await a.db.select('SELECT * FROM peer_trust')).single.keys,
      isNot(contains('endpoint')),
    );
  });
  test('one approval stays pending, interrupted TLS can retry', () async {
    begin(a, b);
    a.approve();
    await expectLater(a.confirm(), throwsA(isA<TransportFailure>()));
    expect(a.policy.attempt!.state, PairState.unresolved);
    expect(b.policy.peers, isEmpty);
    b.approve();
    await a.confirm();
    await a.ping(b);
  });
  test(
    'unchecked comparison, local rejection, cancellation, and stale attempt',
    () async {
      begin(a, b);
      final pending = a.policy.attempt!;
      expect(
        () => a.policy.approve(pending, comparedAllDigits: false),
        throwsA(PeerIssue.mismatch),
      );
      a.policy.cancel(PairState.rejected);
      b.policy.cancel();
      expect(a.policy.outcome, PairState.rejected);
      expect(b.policy.outcome, PairState.cancelled);
      begin(a, b);
      expect(
        () => a.policy.approve(pending, comparedAllDigits: true),
        throwsA(PeerIssue.mismatch),
      );
      expect(a.policy.peers, isEmpty);
    },
  );
  test('remote rejection is authenticated and terminal', () async {
    begin(a, b);
    a.approve();
    b.approve();
    await b.policy.decline(b.policy.attempt!, b.transport);
    expect(a.policy.outcome, PairState.rejected);
    expect(b.policy.outcome, PairState.rejected);
    expect(a.policy.peers, isEmpty);
  });
  test(
    'expiry invalidates an already approved pin before timer cleanup',
    () async {
      begin(a, b);
      a.approve();
      b.approve();
      b.elapsed = PairingPolicy.lifetime;
      expect(b.policy.pinsFor(a.endpoint.address), isEmpty);
      b.policy.expire();
      expect(b.policy.outcome, PairState.expired);
      await expectLater(a.confirm(), throwsA(isA<TransportFailure>()));
    },
  );
  test(
    'a restart discards pending approval and leaves no abandoned rows',
    () async {
      begin(a, b);
      a.approve();
      b.approve();
      await b.restart();
      expect(b.policy.attempt, isNull);
      expect(await b.db.select('SELECT * FROM peer_trust'), isEmpty);
    },
  );
  test('both approved but no privileged ping before commit', () async {
    begin(a, b);
    a.approve();
    b.approve();
    await denied(client(a, b));
    expect(b.policy.peers, isEmpty);
    await a.confirm();
    await a.ping(b);
  });
  test('a lost acknowledgement is recoverable only with both exact attempts', () async {
    begin(a, b);
    a.approve();
    b.approve();
    final session = a.policy.attempt!;
    final msg = session.message(PairAction.confirm);
    // Deliver a real commit but discard the response before local persistence.
    expect(
      await a.transport.send(b.endpoint, session.pin, message: msg),
      PairAction.committed,
    );
    expect(a.policy.peers, isEmpty);
    final time = b.policy.peers.single.pairedAt.millisecondsSinceEpoch;
    await b.restart();
    a.policy.cancel();
    // Simulate a conflicting approval from the same key at a new attempt.
    a.policy.begin(a.offer, b.offer, b.endpoint);
    a.approve();
    final fresh = a.policy.attempt!;
    expect(
      await a.transport.send(
        b.endpoint,
        fresh.pin,
        message: fresh.message(PairAction.confirm),
      ),
      PairAction.rejected,
    );
    expect(b.policy.peers.single.pairedAt.millisecondsSinceEpoch, time);
  });
  test(
    'idempotent retry after responder restart preserves first receipt',
    () async {
      begin(a, b);
      a.approve();
      b.approve();
      final session = a.policy.attempt!;
      await a.transport.send(
        b.endpoint,
        session.pin,
        message: session.message(PairAction.confirm),
      );
      final time = b.policy.peers.single.pairedAt.millisecondsSinceEpoch;
      final endpoint = b.endpoint;
      await b.close();
      await b.open();
      await b.transport.close();
      b.endpoint = endpoint;
      b.transport = PeerTransport(endpoint, b.cert, b.policy, () {});
      await b.transport.listen();
      await a.confirm();
      expect(b.policy.peers.single.pairedAt.millisecondsSinceEpoch, time);
      await a.ping(b);
    },
  );
  test('untrusted client, missing client and changed server at the same address fail closed', () async {
    await pair(a, b);
    final c = await create('c');
    await denied(client(a, b, anonymous: true));
    await denied(client(c, b));
    await expectLater(
      a.transport.send(c.endpoint, a.policy.trustedPin(b.id)!),
      throwsA(isA<TransportFailure>()),
    );
    await a.ping(b);
  });
  test(
    'two distinct pinned client leaves can authenticate independently',
    () async {
      await pair(a, b);
      final c = await create('c');
      await pair(c, b);
      await a.ping(b);
      await c.ping(b);
      await b.policy.revoke(a.id);
      await c.ping(b);
      await expectLater(a.ping(b), throwsA(isA<TransportFailure>()));
    },
  );
  test(
    'same key renewal and replacement cannot overwrite active trust',
    () async {
      await pair(a, b);
      final renewed = await a.identity.openCertificate();
      addTearDown(renewed.dispose);
      expect(
        () => b.policy.begin(b.offer, (
          attempt: requestId(),
          bundle: renewed.bundle,
        ), a.endpoint),
        throwsA(PeerIssue.changed),
      );
      final c = await create('c');
      b.policy.begin(b.offer, c.offer, c.endpoint);
      expect(b.policy.trustedPin(c.id), isNull);
      expect(b.policy.peers.single.id, a.id);
    },
  );
  test('failed trust transaction does not activate a pin', () async {
    await b.db.execute(
      "CREATE TRIGGER refuse BEFORE INSERT ON peer_trust BEGIN SELECT RAISE(ABORT,'blocked'); END",
    );
    begin(a, b);
    a.approve();
    b.approve();
    await expectLater(a.confirm(), throwsA(isA<TransportFailure>()));
    expect(b.policy.outcome, PairState.storageError);
    expect(b.policy.pinsFor(a.endpoint.address), isEmpty);
    expect(a.policy.peers, isEmpty);
    await b.restart();
    expect(b.policy.peers, isEmpty);
  });
  test(
    'active authenticated socket and negotiating socket closed at revocation',
    () async {
      await pair(a, b);
      final active = await client(a, b);
      final raw = await Socket.connect(b.endpoint.address, b.endpoint.port);
      addTearDown(raw.destroy);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(b.transport.incoming, 2);
      final withdrawal = b.policy.revoke(a.id);
      expect(b.policy.pinsFor(a.endpoint.address), isEmpty);
      await denied(Future.value(active));
      await withdrawal;
      await expectLater(a.ping(b), throwsA(isA<TransportFailure>()));
      expect(b.transport.incoming, 0);
    },
  );
  test(
    'offline revocation, concurrent duplicate, restart and fresh pairing',
    () async {
      await pair(a, b);
      await a.transport.close();
      await Future.wait([b.policy.revoke(a.id), b.policy.revoke(a.id)]);
      await b.policy.revoke(a.id);
      await b.restart();
      await a.restart();
      expect(b.policy.peers, isEmpty);
      await expectLater(a.ping(b), throwsA(isA<TransportFailure>()));
      await a.policy.revoke(b.id);
      begin(a, b);
      a.approve();
      expect(b.policy.pinsFor(a.endpoint.address), isEmpty);
      b.approve();
      await b.confirm();
      await b.ping(a);
    },
  );
  for (final failure in ["ABORT,'blocked'", 'IGNORE']) {
    test('revocation with $failure stays blocked, retry writes durable tombstone', () async {
      await pair(a, b);
      await b.db.execute(
        "CREATE TRIGGER refuse BEFORE UPDATE ON peer_trust BEGIN SELECT RAISE($failure); END",
      );
      await expectLater(b.policy.revoke(a.id), throwsA(anything));
      expect(b.policy.blocked(a.id), isTrue);
      await expectLater(a.ping(b), throwsA(isA<TransportFailure>()));
      await b.db.execute('DROP TRIGGER refuse');
      await b.policy.revoke(a.id);
      await b.restart();
      expect(b.policy.peers, isEmpty);
    });
  }
  test('app controller is opt-in, fingerprint stays offline, disable frees listener and discovery', () async {
    await a.transport.close();
    final link = _Link();
    final controller = DevicesController(a.registry, a.identity, link: link);
    addTearDown(controller.close);
    await controller.initialize();
    await a.identity.initialize();
    expect(controller.enabled, isFalse);
    expect(link.opens, 0);
    await controller.enable(a.endpoint);
    expect(controller.enabled, isTrue);
    expect(link.opens, 1);
    final waiting = controller.exchange(b.endpoint);
    await controller.disable();
    await waiting;
    expect(controller.enabled, isFalse);
    expect(link.closes, 1);
    final rebound = await ServerSocket.bind(
      a.endpoint.address,
      a.endpoint.port,
    );
    await rebound.close();
    final udp = await RawDatagramSocket.bind(
      a.endpoint.address,
      a.endpoint.port,
    );
    udp.close();
  });

  test('reusing a successful client context cannot cross revocation', () async {
    await pair(a, b);
    final c = await create('c');
    await pair(c, b);
    final context = SecurityContext(withTrustedRoots: false)
      ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_3
      ..setTrustedCertificatesBytes(pemBytes('CERTIFICATE', b.cert.bundle.der));
    a.cert.install(context);
    for (var i = 0; i < 2; i++) {
      final socket = await client(a, b, reuse: context);
      final id = requestId();
      socket.add(DiagnosticHttp.peerRequest(id, null));
      await socket.flush();
      final response = DiagnosticHttp.response(id, production: true);
      final chunks = await socket.toList().timeout(const Duration(seconds: 4));
      expect(
        response.add(
          Uint8List.fromList(chunks.expand((chunk) => chunk).toList()),
        ),
        isTrue,
      );
    }
    await b.policy.revoke(a.id);
    // Keep the server active for another leaf so failure is meaningful.
    await denied(client(a, b, reuse: context));
    await c.ping(b);
  });
  test('same IP and port serving a different trusted installation cannot satisfy the original pin', () async {
    await pair(a, b);
    final replacement = await create('replacement');
    await pair(a, replacement);
    await b.transport.close();
    await replacement.transport.close();
    replacement.endpoint = b.endpoint;
    replacement.transport = PeerTransport(
      b.endpoint,
      replacement.cert,
      replacement.policy,
      () {},
    );
    await replacement.transport.listen();
    await expectLater(a.ping(b), throwsA(TransportFailure.authentication));
    await a.ping(replacement);
  });
  test(
    'two simultaneous confirmations consume only one approval per side',
    () async {
      begin(a, b);
      a.approve();
      b.approve();
      await Future.wait([a.confirm(), b.confirm()]);
      await a.policy.drain();
      await b.policy.drain();
      expect(await a.registry.load(), hasLength(1));
      expect(await b.registry.load(), hasLength(1));
      await b.ping(a);
    },
  );
  test(
    'mismatched attempt and rejected previous approval cannot be replayed',
    () async {
      begin(a, b);
      a.approve();
      b.approve();
      final old = a.policy.attempt!.message(PairAction.confirm);
      a.policy.cancel();
      b.policy.cancel();
      begin(a, b);
      a.approve();
      b.approve();
      expect(
        await a.transport.send(b.endpoint, a.policy.attempt!.pin, message: old),
        PairAction.rejected,
      );
      expect(b.policy.peers, isEmpty);
      await a.confirm();
      await a.ping(b);
    },
  );
  test(
    'disabling while starting suppresses late startup and releases the port',
    () async {
      await a.transport.close();
      final link = _Link();
      final controller = DevicesController(a.registry, a.identity, link: link);
      addTearDown(controller.close);
      await controller.initialize();
      final starting = controller.enable(a.endpoint);
      await controller.disable();
      await starting;
      expect(controller.enabled, isFalse);
      expect(link.opens, 0);
      final port = await ServerSocket.bind(a.endpoint.address, a.endpoint.port);
      await port.close();
    },
  );
  test(
    'an idle authenticated connection is closed by the production deadline',
    () async {
      await pair(a, b);
      final socket = await client(a, b);
      final elapsed = Stopwatch()..start();
      try {
        expect(
          await socket.toList().timeout(const Duration(seconds: 7)),
          isEmpty,
        );
      } on SocketException {
        // TCP reset is also a closed channel.
      }
      expect(elapsed.elapsedMilliseconds, greaterThan(2000));
      await a.ping(b);
    },
  );
}
