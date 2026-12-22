import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:seekspan/core/security/credentials/platform_store.dart';
import 'package:seekspan/core/security/identity/identity.dart';
import 'package:seekspan/features/devices/presentation/devices_screen.dart';

void main() {
  testWidgets('identity is requested only on explicit input and can retry', (
    tester,
  ) async {
    int calls = 0;
    final pending = Completer<PublicIdentity>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DevicesScreen(
            loadIdentity: () async {
              if (++calls == 1) throw IdentityFailure.invalid;
              return pending.future;
            },
          ),
        ),
      ),
    );
    expect(calls, 0);
    expect(find.text('Show fingerprint'), findsNothing);
    await tester.tap(find.text('Advanced settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Show fingerprint'));
    await tester.tap(find.text('Show fingerprint'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not load'), findsOneWidget);
    expect(find.textContaining('invalid'), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(calls, 2);
    expect(find.text('Loading…'), findsOneWidget);
    const spki =
        'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEC8NtV+MCZN2EB1hvEpPxF30dNugvdiWqgUXx2Dc029jG79ccKRhGch1P/xIDfREW19R3+1i/Yk0kPFA8zTN4hg==';
    final id = PublicIdentity.fromPoint(base64.decode(spki).sublist(26));
    pending.complete(id);
    await tester.pumpAndSettle();
    expect(find.text(groupedFingerprint(id.deviceId)), findsOneWidget);
    expect(find.text('No paired devices'), findsOneWidget);
  });

  testWidgets('a late identity result does not update a disposed screen', (
    tester,
  ) async {
    final pending = Completer<PublicIdentity>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DevicesScreen(loadIdentity: () => pending.future)),
      ),
    );
    expect(find.text('Show fingerprint'), findsNothing);
    await tester.tap(find.text('Advanced settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Show fingerprint'));
    await tester.tap(find.text('Show fingerprint'));
    await tester.pumpWidget(const SizedBox());
    pending.completeError(IdentityFailure.unavailable);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('read-only Android channel storage can be cleared after use', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = PlatformStore.channel;
    const codec = StandardMethodCodec();
    messenger.setMockMessageHandler(channel.name, (data) async {
      final call = codec.decodeMethodCall(data);
      expect(call.method, 'fixture');
      return codec
          .encodeSuccessEnvelope(Uint8List.fromList([1, 2, 3]))
          .asUnmodifiableView();
    });
    addTearDown(() => messenger.setMockMessageHandler(channel.name, null));
    final copy = (await PlatformStore.readAndroidRecord(true, null))!;
    expect(copy, [1, 2, 3]);
    copy.fillRange(0, copy.length, 0);
    expect(copy, [0, 0, 0]);
  });
}
