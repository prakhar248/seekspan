import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/core/networking/protocol/diagnostic_http.dart';
import 'package:seekspan/core/security/identity/identity.dart';
import 'package:seekspan/features/devices/application/devices_controller.dart';
import 'package:seekspan/features/devices/data/peer_registry.dart';
import 'package:seekspan/features/devices/presentation/devices_screen.dart';
import 'package:seekspan/features/indexing/application/indexing_coordinator.dart';
import 'package:seekspan/features/indexing/data/android/android_file_scanner.dart';
import 'package:seekspan/features/indexing/domain/indexed_root.dart';
import 'package:seekspan/features/sharing/application/sharing_service.dart';
import 'package:seekspan/features/sharing/data/sharing_repository.dart';

import 'memory_store.dart';

void main() {
  late DatabaseService db;
  late DevicesController devices;
  late SharingService sharing;
  late TrustedPeer peer;
  late bool available;
  setUp(() async {
    final temp = await Directory.systemTemp.createTemp('share-ui-');
    db = await DatabaseService.open(databasePath: '${temp.path}/ui.db');
    final registry = PeerRegistry(db);
    final identity = DeviceIdentityService(MemoryStore());
    final other = await DeviceIdentityService(MemoryStore()).openCertificate();
    await registry.recordApproval(
      TrustedPeer(
        other.bundle,
        (await identity.initialize()).deviceId,
        requestId(),
        requestId(),
        DateTime.now(),
      ),
    );
    devices = DevicesController(registry, identity);
    await devices.initialize();
    peer = devices.policy.peers.single;
    available = true;
    final engine = IndexingCoordinator.forFixture(
      db,
      IndexedPlatform.windows,
      const AndroidFileScanner(),
      (_, _) async => available,
    );
    sharing = SharingService(
      SharingRepository(db),
      devices.policy,
      engine,
      () => devices.enabled,
    );
    addTearDown(() async {
      await sharing.close();
      await devices.close();
      await engine.dispose();
      await identity.close();
      other.dispose();
      await db.close();
      await temp.delete(recursive: true);
    });
  });

  Future<void> flush(WidgetTester t) async {
    // Real worker replies need event-loop time between the fake widget frames.
    for (var i = 0; i < 30; i++) {
      await t.runAsync(() => db.select('SELECT 1'));
      await t.pump(const Duration(milliseconds: 80));
      if (find.byType(LinearProgressIndicator).evaluate().isEmpty && i > 4) {
        break;
      }
    }
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Future<void> tap(WidgetTester t, String text) async {
    final f = find.text(text);
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await t.pump();
    await flush(t);
  }

  Future<void> show(
    WidgetTester t, {
    bool small = false,
    bool empty = false,
  }) async {
    if (!empty) {
      await t.runAsync(
        () => db.execute('''
      INSERT INTO indexed_roots(display_name,locator,platform,status,created_at,last_indexed_at)
      VALUES('Reports','sensitive-locator','windows','indexed',1,2)
    '''),
      );
    }
    await t.binding.setSurfaceSize(
      small ? const Size(340, 720) : const Size(1280, 860),
    );
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      MaterialApp(
        theme: small ? ThemeData.dark() : ThemeData.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(small ? 1.75 : 1)),
          child: child!,
        ),
        home: Scaffold(
          body: DevicesScreen(
            controller: devices,
            sharing: sharing,
            loadIdentity: () async => throw StateError('offline'),
          ),
        ),
      ),
    );
    await tap(t, 'Manage shared folders');
    expect(find.text(peer.displayName), findsOneWidget);
    expect(find.textContaining('sensitive-locator'), findsNothing);
    expect(find.textContaining('Networking off'), findsOneWidget);
  }

  List<bool> values(WidgetTester t) => t
      .widgetList<SwitchListTile>(find.byType(SwitchListTile))
      .map((s) => s.value)
      .toList();

  testWidgets('empty local index offers guidance without grants', (t) async {
    await show(t, empty: true);
    expect(find.textContaining('Add a folder in My folders'), findsOneWidget);
    expect(values(t), isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'keyboard activation opens consent and Escape leaves the folder private',
    (t) async {
      await show(t);
      final row = find.byType(SwitchListTile).first;
      await t.ensureVisible(row);
      await t.pumpAndSettle();
      bool inRow() {
        final focus = FocusManager.instance.primaryFocus?.context;
        return focus != null &&
            focus.findAncestorWidgetOfExactType<SwitchListTile>() ==
                t.widget(row);
      }

      for (var i = 0; i < 10 && !inRow(); i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pumpAndSettle();
      }
      expect(inRow(), isTrue);
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pumpAndSettle();
      expect(find.text('Allow searches?'), findsOneWidget);
      final dialog = find.byType(AlertDialog);
      for (final detail in [
        'Reports',
        'Folder ID',
        'Last scanned',
        'without downloading files',
      ]) {
        expect(
          find.descendant(of: dialog, matching: find.textContaining(detail)),
          findsOneWidget,
        );
      }
      expect(find.textContaining('sensitive-locator'), findsNothing);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(values(t), [false, false]);
      await t.pumpWidget(const SizedBox());
    },
  );

  for (final small in [false, true]) {
    testWidgets(
      'offline sharing, explicit consent and withdrawal on ${small ? 'mobile' : 'desktop'}',
      (t) async {
        await show(t, small: small);
        expect(find.text('No folders shared'), findsOneWidget);
        expect(values(t), [false, false]);
        expect(
          t
              .widgetList<SwitchListTile>(find.byType(SwitchListTile))
              .last
              .onChanged,
          isNull,
        );
        await tap(t, 'Allow searches');
        await tap(t, 'Allow search');
        expect(values(t), [true, false, false]);
        expect(find.textContaining('Permissions saved'), findsOneWidget);
        await tap(t, 'Allow downloads');
        expect(
          find.textContaining('read actual file contents'),
          findsOneWidget,
        );
        await tap(t, 'Cancel');
        expect(values(t), [true, false, false]);
        await tap(t, 'Allow downloads');
        await tap(t, 'Allow download');
        expect(values(t), [true, true, false]);
        await tap(t, 'Allow downloads');
        expect(values(t), [true, false, false]);
        await tap(t, 'Allow downloads');
        await tap(t, 'Allow download');
        expect(values(t), [true, true, false]);
        await tap(t, 'Allow image text searches');
        expect(find.textContaining('retain snippets'), findsOneWidget);
        await tap(t, 'Cancel');
        expect(values(t), [true, true, false]);
        await tap(t, 'Allow image text searches');
        await tap(t, 'Allow image text');
        expect(values(t), [true, true, true]);
        await tap(t, 'Allow downloads');
        expect(values(t), [true, false, true]);
        await tap(t, 'Allow downloads');
        await tap(t, 'Allow download');
        expect(values(t), [true, true, true]);
        available = false;
        await t.tap(find.byTooltip('Refresh permissions'));
        await flush(t);
        expect(find.textContaining('Unavailable'), findsOneWidget);
        await tap(t, 'Allow searches');
        expect(values(t), [false, false]);
        expect(
          await t.runAsync(() => db.select('SELECT * FROM peer_root_grants')),
          isEmpty,
        );
        await t.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('ignored persistence is visible, revoked editor loses controls', (
    t,
  ) async {
    await show(t);
    await t.runAsync(
      () => db.execute(
        'CREATE TRIGGER ignore_save BEFORE INSERT ON peer_root_grants BEGIN SELECT RAISE(IGNORE); END',
      ),
    );
    await tap(t, 'Allow searches');
    await tap(t, 'Allow search');
    expect(find.textContaining('Change unconfirmed'), findsOneWidget);
    expect(values(t), [false, false]);
    await t.runAsync(() => devices.revoke(peer.id));
    await flush(t);
    expect(find.textContaining('Sharing is blocked'), findsOneWidget);
    expect(values(t), isEmpty);
    await t.pumpWidget(const SizedBox());
  });
}
