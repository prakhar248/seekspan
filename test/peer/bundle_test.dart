import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/security/identity/identity.dart';

import 'memory_store.dart';

void main() {
  final service = DeviceIdentityService(MemoryStore());
  late PeerCertificate a, b;
  setUpAll(() async {
    a = await service.openCertificate();
    b = await DeviceIdentityService(MemoryStore()).openCertificate();
  });
  tearDownAll(() {
    a.dispose();
    b.dispose();
  });
  test(
    'production profile verifies and exact pin survives a cold load',
    () async {
      final text = a.bundle.encode();
      expect(text.length, lessThan(PublicBundle.maxBytes));
      final decoded = await PublicBundle.import(text, b.bundle.id);
      expect(decoded.der, a.bundle.der);
      final reopened = await service.openCertificate(saved: text);
      expect(reopened.bundle.encode(), text);
      reopened.dispose();
    },
  );
  test('renewal preserves public identity but changes leaf', () async {
    final next = await service.openCertificate();
    expect(next.bundle.id, a.bundle.id);
    expect(next.bundle.der, isNot(a.bundle.der));
    next.dispose();
  });
  test('cannot install another key’s certificate', () async {
    await expectLater(
      service.openCertificate(saved: b.bundle.encode()),
      throwsA(IdentityFailure.invalid),
    );
  });
  test('self pairing rejected', () async {
    await expectLater(
      PublicBundle.import(a.bundle.encode(), a.bundle.id),
      throwsA(BundleFailure.self),
    );
  });
  test('validly signed expired or future certificate rejected', () async {
    for (final days in [-731, 1]) {
      final old = await service.openCertificate(
        issued: DateTime.now().add(Duration(days: days)),
      );
      await expectLater(
        PublicBundle.import(old.bundle.encode(), b.bundle.id),
        throwsA(BundleFailure.expired),
      );
      old.dispose();
    }
  });
  for (final field in [
    'deviceId',
    'certificateId',
    'protocol',
    'version',
    'spki',
    'certificate',
    'r',
    'issued',
    'extra',
    'algorithm',
    'duplicate',
    'oversize',
    'malformed',
  ]) {
    test('reject invalid public card • $field', () async {
      final values = jsonDecode(a.bundle.encode()) as Map<String, dynamic>;
      final other = jsonDecode(b.bundle.encode()) as Map;
      final original = a.bundle.encode();
      String invalid;
      switch (field) {
        case 'oversize':
          invalid = 'x' * 1301;
        case 'malformed':
          invalid = '{';
        case 'duplicate':
          invalid = original.replaceFirst('{', '{"version":1,');
        case 'algorithm':
          final bytes = base64.decode(values['spki'] as String)..[12] = 99;
          values['spki'] = base64.encode(bytes);
          invalid = jsonEncode(values);
        default:
          values[field] = switch (field) {
            'protocol' || 'version' => 2,
            'issued' => (values['issued'] as int) - 1,
            'extra' => 'label',
            _ => other[field],
          };
          invalid = jsonEncode(values);
      }
      await expectLater(
        PublicBundle.import(invalid, b.bundle.id),
        throwsA(BundleFailure.invalid),
      );
    });
  }
}
