import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/networking/endpoint.dart';
import 'package:seekspan/core/networking/protocol/diagnostic_http.dart';
import 'package:seekspan/core/networking/protocol/qr_fields.dart';
import 'package:seekspan/core/networking/protocol/qr_invitation.dart';
import 'package:seekspan/core/security/identity/identity.dart';
import 'package:seekspan/features/devices/application/qr_pairing.dart';

import 'memory_store.dart';

void main() {
  final windows = LanEndpoint.parse('192.168.137.1:47281');
  final android = LanEndpoint.parse('192.168.137.197:47281');
  final now = DateTime.utc(2026, 12, 13);
  late PeerCertificate host, client;
  late QrInvitation invite;
  QrInvitation decode(String s) => QrInvitation.decode(s, android, now);
  String edit(int index, Object? value) =>
      jsonEncode((jsonDecode(invite.encode()) as List)..[index] = value);
  setUpAll(() async {
    host = await DeviceIdentityService(MemoryStore()).openCertificate();
    client = await DeviceIdentityService(MemoryStore()).openCertificate();
  });
  tearDownAll(() {
    host.dispose();
    client.dispose();
  });
  setUp(
    () => invite = QrInvitation.create(
      'मेरा लैपटॉप 東京',
      windows,
      host.bundle,
      now,
    ),
  );

  test('canonical optical round trip including unicode and both hashes', () {
    final result = decode(invite.encode());
    expect(result.encode(), invite.encode());
    expect(result.name, 'मेरा लैपटॉप 東京');
    expect(result.id, host.bundle.id);
    expect(result.leaf, host.bundle.certificateId);
    expect(result.expires, now.add(QrInvitation.lifetime));
    expect(result.toString(), isNot(contains(result.session)));
    expect(
      () => result.requireHost(client.bundle),
      throwsA(QrFailure.identity),
    );
    for (final field in [4, 5]) {
      final changed = decode(edit(field, '0' * 64));
      expect(
        () => changed.requireHost(host.bundle),
        throwsA(QrFailure.identity),
      );
    }
  });

  test('rollback between issuance and deadline construction never grants more than five minutes', () {
    var elapsed = Duration.zero;
    final clock = QrDeadline(
      invite.expires,
      () => now.subtract(const Duration(hours: 1)),
      () => elapsed,
    );
    expect(clock.remaining(), QrInvitation.lifetime);
    elapsed = QrInvitation.lifetime;
    expect(clock.remaining(), Duration.zero);
  });

  test('observed expiry stays terminal even before periodic cleanup', () {
    var wall = now;
    final clock = QrDeadline(invite.expires, () => wall, () => Duration.zero);
    wall = invite.expires;
    expect(clock.remaining(), Duration.zero);
    wall = now;
    expect(clock.remaining(), Duration.zero);
  });

  test('256-bit canonical tokens and independent UUIDs are fresh', () {
    final tokens = <String>{}, ids = <String>{};
    for (var i = 0; i < 128; i++) {
      final fresh = QrInvitation.create('Windows', windows, host.bundle, now);
      final token = (jsonDecode(fresh.encode()) as List).last as String;
      expect(qrBytes(token), hasLength(32));
      expect(tokens.add(token), isTrue);
      expect(ids.add(fresh.session), isTrue);
      expect(DiagnosticHttp.uuid.hasMatch(fresh.session), isTrue);
      fresh.destroy();
      expect(fresh.encode, throwsA(QrFailure.invalid));
    }
  });
  test('strict identifier and version', () {
    expect(() => decode(edit(0, 'seekspan')), throwsA(QrFailure.invalid));
    expect(() => decode(edit(1, 2)), throwsA(QrFailure.version));
    expect(() => decode(edit(1, 1.0)), throwsA(QrFailure.invalid));
  });
  test(
    'malformed, nested, oversized, noncanonical, missing and extra fields',
    () {
      final encoded = invite.encode();
      for (final text in [
        '',
        'https://example.invalid',
        '[]',
        '{',
        '\u0000',
        '[' * 400,
        'a' * 401,
        '{"a":1,"a":1}',
        ' $encoded',
        '$encoded\n',
        encoded.replaceFirst('seekspan', r'seek\u0073pan'),
        jsonEncode((jsonDecode(encoded) as List)..removeLast()),
        jsonEncode((jsonDecode(encoded) as List)..add(1)),
        for (var i = 0; i < 9; i++) edit(i, null),
        edit(2, qrBase64([0xff])),
        edit(2, qrBase64(utf8.encode('x\u202ey'))),
        edit(2, qrBase64(utf8.encode('x\n y'))),
        edit(2, qrBase64(utf8.encode('x' * 49))),
        edit(4, 'a' * 63),
        edit(4, 'A' * 64),
        edit(5, 'z' * 64),
        edit(6, '1' * 36),
        edit(6, requestId().toUpperCase()),
        edit(7, 1.5),
        edit(8, 'x' * 42),
        edit(8, 'x' * 43),
        edit(8, '=' * 43),
        edit(8, 'A' * 43 + '='),
      ]) {
        expect(() => decode(text), throwsA(QrFailure.invalid));
      }
    },
  );
  for (final value in [
    '127.0.0.1:47281',
    '169.254.2.1:47281',
    '224.0.0.1:47281',
    '8.8.8.8:47281',
    '10.1.1.2:47281',
    '192.168.137.197:47281',
    '192.168.137.0:47281',
    '192.168.137.255:47281',
    '192.168.137.001:47281',
    '192.168.137.1:80',
    '192.168.137.1:047281',
    '192.168.137.1:47281/',
    'localhost:47281',
    '[::1]:47281',
  ]) {
    test('reject destination $value before any network access', () {
      expect(() => decode(edit(3, value)), throwsA(isA<QrFailure>()));
    });
  }
  test('expired and future bounds, monotonic cap against clock rollback', () {
    expect(
      () => decode(edit(7, now.millisecondsSinceEpoch)),
      throwsA(QrFailure.expired),
    );
    expect(
      () => decode(edit(7, invite.expires.millisecondsSinceEpoch + 1)),
      throwsA(QrFailure.invalid),
    );
    var wall = now, elapsed = Duration.zero;
    final clock = QrDeadline(invite.expires, () => wall, () => elapsed);
    wall = now.subtract(const Duration(days: 1));
    elapsed = QrInvitation.lifetime;
    expect(clock.remaining(), Duration.zero);
  });
  test(
    'claim HMAC binds both offers, names, address, expiry, nonce and leaves',
    () {
      final phone = (attempt: requestId(), bundle: client.bundle);
      final pc = (attempt: requestId(), bundle: host.bundle);
      final message = decode(invite.encode()).claim(phone, pc, 'Nord 4');
      expect(invite.verifies(message, phone, pc), isTrue);
      expect(
        invite.verifies(message, (
          attempt: requestId(),
          bundle: client.bundle,
        ), pc),
        isFalse,
      );
      expect(
        invite.verifies(message, phone, (
          attempt: requestId(),
          bundle: host.bundle,
        )),
        isFalse,
      );
      for (final changed in [
        edit(2, encodeLabel('Attacker')),
        edit(3, '192.168.137.2:47281'),
        edit(6, requestId()),
        edit(7, invite.expires.millisecondsSinceEpoch - 1),
        edit(8, qrBase64(Uint8List(32))),
      ]) {
        expect(decode(changed).verifies(message, phone, pc), isFalse);
      }
      final body = message.encode();
      expect(body, isNot(contains((jsonDecode(invite.encode()) as List).last)));
      expect(
        message.withAction(PairAction.claimed).encode(),
        isNot(contains(message.proof!)),
      );
      expect(
        () => PairMessage.parse(body, reply: true),
        throwsA(ProtocolFailure.invalid),
      );
      expect(
        () => PairMessage.parse(
          body.replaceFirst(message.proof!, 'bad'),
          reply: false,
        ),
        throwsA(ProtocolFailure.invalid),
      );
      final tampered = PairMessage.parse(
        body.replaceFirst(encodeLabel('Nord 4'), encodeLabel('Other')),
        reply: false,
      );
      expect(invite.verifies(tampered, phone, pc), isFalse);
      expect(
        () => DiagnosticHttp.request().add(
          DiagnosticHttp.peerRequest(requestId(), message),
        ),
        throwsA(ProtocolFailure.invalid),
      );
    },
  );
}
