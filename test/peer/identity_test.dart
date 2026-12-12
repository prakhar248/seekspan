import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/security/credentials/windows_store.dart';
import 'package:seekspan/core/security/identity/identity.dart';

import 'memory_store.dart';

void main() {
  test('new installation, concurrent callers and cold restart', () async {
    final store = MemoryStore();
    final service = DeviceIdentityService(store);
    final all = await Future.wait([
      for (int i = 0; i < 8; i++) service.initialize(),
      DeviceIdentityService(store).initialize(),
    ]);
    expect(all.map((a) => a.deviceId).toSet(), hasLength(1));
    expect(store.writes, 1);
    await service.close();
    await expectLater(service.initialize(), throwsA(IdentityFailure.closed));
    final restart = await DeviceIdentityService(store).initialize();
    expect(restart.deviceId, all.first.deviceId);
    expect(
      (await DeviceIdentityService(MemoryStore()).initialize()).deviceId,
      isNot(restart.deviceId),
    );
  });

  test('Windows CNG public vector matches Android KeyFactory and Dart DER', () {
    const expected =
        'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEC8NtV+MCZN2EB1hvEpPxF30dNugvdiWqgUXx2Dc029jG79ccKRhGch1P/xIDfREW19R3+1i/Yk0kPFA8zTN4hg==';
    final point = base64.decode(expected).sublist(26);
    final identity = PublicIdentity.fromPoint(point);
    expect(jsonDecode(jsonEncode(identity)), {
      'version': 1,
      'spki': expected,
      'deviceId':
          '93b640c00be431108b4c0c2ae5edb3c74450895090925400e02daeee0b1b28bf',
    });
    expect(() => identity.spki[0] = 0, throwsUnsupportedError);
    expect(
      () => PublicIdentity.fromPoint(point.sublist(1)),
      throwsA(IdentityFailure.invalid),
    );
  });

  test('unavailable storage fails closed and can be retried', () async {
    final store = MemoryStore()..fail = true;
    final service = DeviceIdentityService(store);
    await expectLater(
      service.initialize(),
      throwsA(IdentityFailure.unavailable),
    );
    expect(store.writes, 0);
    store.fail = false;
    await service.initialize();
    expect(store.writes, 1);
  });

  test('corrupted existing credential is never replaced', () async {
    final store = MemoryStore();
    await DeviceIdentityService(store).initialize();
    store.record![40] ^= 1;
    await expectLater(
      DeviceIdentityService(store).initialize(),
      throwsA(IdentityFailure.invalid),
    );
    store.record = Uint8List(0);
    await expectLater(
      DeviceIdentityService(store).initialize(),
      throwsA(IdentityFailure.invalid),
    );
    expect(store.writes, 1);
  });

  test('interrupted after commit reuses first writer', () async {
    final store = MemoryStore()..interrupt = true;
    final service = DeviceIdentityService(store);
    await expectLater(
      service.initialize(),
      throwsA(IdentityFailure.unavailable),
    );
    await service.initialize();
    expect(store.writes, 1);
  });

  group('native current-user DPAPI', () {
    late Directory dir;
    late File sealed;
    Future<PublicIdentity> open() =>
        DeviceIdentityService(WindowsStore(dir.path)).initialize();
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('seekspan-dpapi-');
      sealed = File('${dir.path}/installation.dpapi');
    });
    tearDown(() => dir.delete(recursive: true));
    test('independent workers install once and reopen', () async {
      final all = await Future.wait([open(), open(), open()]);
      expect(all.map((p) => p.deviceId).toSet(), hasLength(1));
      expect((await open()).deviceId, all.first.deviceId);
      expect(await sealed.length(), greaterThan(65));
      final other = DeviceIdentityService(
        WindowsStore(dir.path, fixture: true),
      );
      expect((await other.initialize()).deviceId, isNot(all.first.deviceId));
    });
    test('missing or altered ciphertext fails closed', () async {
      await open();
      final data = await sealed.readAsBytes();
      data[data.length - 1] ^= 1;
      await sealed.writeAsBytes(data);
      await expectLater(open(), throwsA(IdentityFailure.unavailable));
      await sealed.delete();
      await expectLater(open(), throwsA(IdentityFailure.unavailable));
      expect(sealed.existsSync(), isFalse);
    });
    test('replays intact staging and rejects partial data', () async {
      final first = await open();
      final pending = await sealed.rename('${dir.path}/installation.pending');
      await File('${dir.path}/installation.lock').writeAsBytes([]);
      expect((await open()).deviceId, first.deviceId);
      await sealed.delete();
      await File('${dir.path}/installation.lock').writeAsBytes([]);
      await pending.writeAsBytes([1, 2, 3]);
      await expectLater(open(), throwsA(IdentityFailure.unavailable));
    });
  }, skip: !Platform.isWindows);
}
