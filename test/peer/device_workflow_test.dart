import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/core/networking/endpoint.dart';
import 'package:seekspan/core/networking/protocol/diagnostic_http.dart';
import 'package:seekspan/core/security/identity/identity.dart';
import 'package:seekspan/features/devices/application/devices_controller.dart';
import 'package:seekspan/features/devices/application/pairing_policy.dart';
import 'package:seekspan/features/devices/data/peer_registry.dart';
import 'package:seekspan/features/devices/presentation/devices_screen.dart';

import 'memory_store.dart';

void main() {
  late Directory dir;
  late DatabaseService db;
  late DevicesController devices;
  late DeviceIdentityService identity;
  late PeerCertificate other;
  late PeerRegistry registry;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('devices-ui-');
    db = await DatabaseService.open(databasePath: '${dir.path}/test.db');
    registry = PeerRegistry(db);
    identity = DeviceIdentityService(
      MemoryStore(),
      mayCreate: registry.mayCreateIdentity,
    );
    other = await DeviceIdentityService(MemoryStore()).openCertificate();
    devices = DevicesController(registry, identity);
    addTearDown(() async {
      await devices.close();
      other.dispose();
      await identity.close();
      await db.close();
      await dir.delete(recursive: true);
    });
  });
  Future<void> show(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
            child: DevicesScreen(
              controller: devices,
              loadIdentity: identity.initialize,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, String text) async {
    final button = find.text(text);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'verification is gated, full groups visible, cancel clears approval on a narrow screen',
    (tester) async {
      await tester.runAsync(() async {
        await devices.initialize();
        final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final endpoint = LanEndpoint.loopback(free.port);
        await free.close();
        await devices.enable(endpoint);
        devices.policy.begin(
          (attempt: requestId(), bundle: devices.publicIdentity!),
          (attempt: requestId(), bundle: other.bundle),
          LanEndpoint.loopback(47282),
        );
      });
      await show(tester);
      expect(find.text(groupedFingerprint(other.bundle.id)), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Approve pairing'),
            )
            .onPressed,
        isNull,
      );
      await tester.ensureVisible(find.byType(Checkbox));
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await press(tester, 'Approve pairing');
      expect(devices.policy.attempt!.state, PairState.approved);
      expect(find.text('Finish pairing'), findsOneWidget);
      expect(find.text('No paired devices'), findsOneWidget);
      await press(tester, 'Cancel pairing');
      expect(devices.policy.attempt, isNull);
      expect(find.text('Finish pairing'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'offline trust visible, revocation requires explicit confirmation',
    (tester) async {
      await tester.runAsync(() async {
        await registry.recordApproval(
          TrustedPeer(
            other.bundle,
            (await identity.initialize()).deviceId,
            requestId(),
            requestId(),
            DateTime.now().toUtc(),
          ),
        );
        await devices.initialize();
      });
      await show(tester);
      expect(find.textContaining('Offline · Networking off'), findsOneWidget);
      await press(tester, 'Revoke');
      await press(tester, 'Keep device');
      expect(devices.policy.peers, hasLength(1));
      await press(tester, 'Revoke');
      await press(tester, 'Revoke device');
      // Queue behind the real write and then flush the widget test zone.
      final remaining = await tester.runAsync(
        () => db.select(
          'SELECT device_id FROM peer_trust WHERE revoked_at IS NULL',
        ),
      );
      expect(remaining, isEmpty);
      await tester.pumpAndSettle();
      expect(find.text('No paired devices'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
