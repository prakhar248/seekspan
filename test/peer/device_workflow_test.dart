import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/features/devices/presentation/pairing_code.dart';
import 'package:seekspan/features/devices/presentation/qr_scanner.dart';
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
  Future<void> show(
    WidgetTester tester, {
    List<LocalNetwork> networks = const [],
  }) async {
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
              networks: () async => networks,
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

  Future<void> enable(WidgetTester tester) async {
    await tester.runAsync(() async {
      await devices.initialize();
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final endpoint = LanEndpoint.loopback(socket.port);
      await socket.close();
      await devices.enable(endpoint);
    });
  }

  for (final count in [0, 1, 2]) {
    testWidgets('network consent with $count eligible connections', (t) async {
      await t.runAsync(devices.initialize);
      await show(
        t,
        networks: [
          if (count > 0)
            (name: 'Wi-Fi', endpoint: LanEndpoint.parse('192.168.1.2:47281')),
          if (count > 1)
            (
              name: 'Ethernet',
              endpoint: LanEndpoint.parse('192.168.2.2:47281'),
            ),
        ],
      );
      expect(find.text('Show fingerprint'), findsNothing);
      await press(t, 'Connect a device');
      if (count == 0) {
        expect(find.textContaining('No supported network'), findsOneWidget);
      } else {
        expect(
          find.text('Turn on'),
          count == 1 ? findsOneWidget : findsNothing,
        );
        expect(
          find.textContaining('Turn on for'),
          findsNWidgets(count == 1 ? 0 : 2),
        );
        expect(find.textContaining('192.168.'), findsNothing);
        await press(t, 'Cancel');
      }
      expect(devices.enabled, isFalse);
      expect(devices.publicIdentity, isNull);
      expect(find.byType(QrScanner), findsNothing);
      await press(t, 'Advanced settings');
      expect(find.text('Show fingerprint'), findsOneWidget);
    });
  }

  testWidgets('QR onboarding leaves networking and camera off until selected', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await tester.runAsync(devices.initialize);
      await show(tester);
      expect(find.text('Connect a device'), findsOneWidget);
      expect(find.byType(PairingCode), findsNothing);
      expect(devices.enabled, isFalse);
      expect(devices.qr.active, isFalse);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'incoming QR shows both keys, enforces comparison and shows durable success',
    (tester) async {
      await enable(tester);
      var left = const Duration(minutes: 2, seconds: 13);
      final policy = devices.policy;
      policy.begin(
        (attempt: requestId(), bundle: devices.publicIdentity!),
        (attempt: requestId(), bundle: other.bundle),
        LanEndpoint.loopback(47282),
        window: PairWindow(true, 'Nord 4', () => left),
      );
      await tester.pumpWidget(
        MaterialApp(home: QrPairingPage(devices, host: true)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Expires in 02:13'), findsOneWidget);
      expect(find.text('Pairing request · Nord 4'), findsOneWidget);
      expect(find.text(groupedFingerprint(other.bundle.id)), findsOneWidget);
      expect(
        find.text(groupedFingerprint(devices.publicIdentity!.id)),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Approve pairing'),
            )
            .onPressed,
        isNull,
      );
      left -= const Duration(seconds: 1);
      policy.changed();
      await tester.pumpAndSettle();
      expect(find.text('Expires in 02:12'), findsOneWidget);
      await tester.ensureVisible(find.byType(Checkbox));
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await press(tester, 'Approve pairing');
      expect(find.text('Finish pairing'), findsNothing);
      expect(policy.peers, isEmpty);
      final a = policy.attempt!;
      final answer = await tester.runAsync(
        () => policy.receive(
          a.pin,
          PairMessage(
            PairAction.confirm,
            a.remote.bundle.id,
            a.local.bundle.id,
            a.remote.attempt,
            a.local.attempt,
          ),
        ),
      );
      expect(answer, PairAction.committed);
      await tester.pumpAndSettle();
      expect(find.textContaining('Paired on this device'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      'Windows code, countdown, refresh and route cancellation dark=$dark',
      (tester) async {
        await enable(tester);
        await tester.runAsync(devices.presentQr);
        final old = devices.qr.displayed!;
        final nav = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: nav,
            theme: dark ? ThemeData.dark() : ThemeData.light(),
            home: const SizedBox(),
          ),
        );
        nav.currentState!.push<bool>(
          MaterialPageRoute(builder: (_) => QrPairingPage(devices, host: true)),
        );
        await tester.pumpAndSettle();
        expect(find.byType(PairingCode), findsOneWidget);
        expect(find.textContaining('Expires in '), findsOneWidget);
        expect(find.text('Pair manually'), findsOneWidget);
        expect(find.textContaining(old.session), findsNothing);
        await tester.runAsync(() async {
          final button = tester.widget<FilledButton>(
            find.ancestor(
              of: find.text('Refresh QR'),
              matching: find.byWidgetPredicate((w) => w is FilledButton),
            ),
          );
          await (button.onPressed! as Future<void> Function())();
        });
        await tester.pumpAndSettle();
        expect(devices.qr.displayed!.session, isNot(old.session));
        await press(tester, 'Cancel');
        expect(devices.qr.active, isFalse);
        expect(devices.policy.attempt, isNull);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final entry in {
    'denied': 'was denied',
    'blocked': 'is blocked',
    'unavailable': 'Back camera unavailable',
  }.entries) {
    testWidgets('Android scanner ${entry.key} permission and manual fallback', (
      tester,
    ) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      const channel = MethodChannel('seekspan/camera');
      var requests = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        requests++;
        return entry.key;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await enable(tester);
      await show(tester);
      expect(requests, 0);
      await press(tester, 'Connect a device');
      expect(requests, 1);
      expect(find.textContaining(entry.value), findsOneWidget);
      expect(find.byType(AndroidView), findsNothing);
      await press(tester, 'Pair manually');
      expect(find.text('Other device’s address'), findsOneWidget);
      expect(requests, 1);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'invalid scan closes scanner once, redacts the payload and allows retry',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      const channel = MethodChannel('seekspan/camera');
      messenger.setMockMethodCallHandler(channel, (call) async => 'denied');
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await enable(tester);
      await tester.pumpWidget(
        MaterialApp(home: QrPairingPage(devices, host: false)),
      );
      await tester.pumpAndSettle();
      final read = tester.widget<QrScanner>(find.byType(QrScanner)).onRead;
      read('hostile-private-value', 'phone');
      read('second', 'phone');
      await tester.pumpAndSettle();
      expect(find.byType(QrScanner), findsNothing);
      expect(find.textContaining('Invalid Seekspan'), findsOneWidget);
      expect(find.textContaining('hostile'), findsNothing);
      expect(devices.qr.active, isFalse);
      await press(tester, 'Scan again');
      expect(find.byType(QrScanner), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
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
      await press(tester, 'Remove device');
      await press(tester, 'Keep device');
      expect(devices.policy.peers, hasLength(1));
      await press(tester, 'Remove device');
      await press(tester, 'Remove');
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
