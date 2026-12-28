import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/app/services/app_services.dart';
import 'package:seekspan/core/database/database_exception.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/features/indexing/application/indexing_coordinator.dart';
import 'package:seekspan/features/indexing/application/indexing_session.dart';
import 'package:seekspan/features/indexing/data/android/android_storage_access.dart';
import 'package:seekspan/features/indexing/data/index_run_repository.dart';
import 'package:seekspan/features/indexing/domain/file_scanner.dart';
import 'package:seekspan/features/indexing/domain/indexed_root.dart';
import 'package:seekspan/features/indexing/domain/scan_event.dart';
import 'package:seekspan/features/indexing/domain/scan_summary.dart';
import 'package:seekspan/features/indexing/domain/scanned_file.dart';
import 'package:sqlite3/sqlite3.dart';

class _Scanner implements FileScanner, ScanSession {
  ScanStatus status = ScanStatus.complete;
  var scans = 0;
  @override
  ScanSession scan(String authorizedRootLocator) {
    scans++;
    return this;
  }

  static const progress = ScanProgress(
    filesDiscovered: 1,
    directoriesVisited: 1,
  );
  @override
  Stream<ScanBatch> get batches => Stream.value(
    ScanBatch(
      files: const [
        ScannedFile(name: 'Literal%_.txt', extension: 'txt', locator: 'secret'),
      ],
      issues: [],
      progress: progress,
    ),
  );
  @override
  Future<ScanSummary> get summary async => ScanSummary(status, progress);
  @override
  Future<ScanSummary> cancel() => summary;
}

Future<void> query(AppServices app) async {
  final ready = Completer<void>();
  void observe() {
    if (!app.search.loading && !ready.isCompleted) ready.complete();
  }

  app.search.addListener(observe);
  app.search.type('%_');
  await ready.future.timeout(const Duration(seconds: 3));
  app.search.removeListener(observe);
  expect(app.search.error, isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String path;
  late DatabaseService worker;
  late _Scanner scanner;
  late bool allowed;
  setUp(() async {
    final temp = await Directory.systemTemp.createTemp('seekspan-app-');
    addTearDown(() => temp.delete(recursive: true));
    path = '${temp.path}/test.db';
    scanner = _Scanner();
    allowed = true;
  });

  Future<AppServices> open() async {
    final services = await AppServices.open(
      databasePath: path,
      createCoordinator: (database) async {
        worker = database;
        return IndexingCoordinator.forFixture(
          database,
          IndexedPlatform.windows,
          scanner,
          (_, _) async => allowed,
        );
      },
      pickWindows: () async => r'C:\synthetic\Fixture',
    );
    addTearDown(services.close);
    return services;
  }

  test('one worker, initial publication, failed refresh, interrupted recovery and removal', () async {
    var app = await open();
    expect(worker.capabilities.schemaVersion, 7);
    expect(app.sharing, isNotNull);
    expect(app.index.folders, isEmpty);
    final phases = <IndexPhase>{};
    app.index.addListener(() {
      final session = app.index.session;
      if (session != null) {
        session.progress.addListener(
          () => phases.add(session.progress.value.phase),
        );
      }
    });
    await app.index.add();
    expect(
      phases,
      containsAll([
        IndexPhase.scanning,
        IndexPhase.staging,
        IndexPhase.publishing,
      ]),
    );
    final root = app.index.folders.values.single;
    expect(root.name, 'Fixture');
    expect(root.files, 1);
    expect(root.lastSuccess, isNotNull);
    await app.index.add();
    expect(app.index.error, contains('already registered'));
    expect(scanner.scans, 1);
    scanner.status = ScanStatus.incomplete;
    await app.index.refresh(root.id);
    expect(app.index.folders[root.id]!.outcome, IndexOutcome.incomplete);
    await query(app);
    expect(app.search[0].name, 'Literal%_.txt');
    await IndexRunRepository(worker).begin('interrupted', root.id);
    await Future.wait([app.close(), app.close()]);
    app = await open();
    final reopened = app.index.folders[root.id]!;
    expect(reopened.outcome, IndexOutcome.interrupted);
    expect(reopened.lastSuccess, root.lastSuccess);
    expect(reopened.files, 1);
    expect(scanner.scans, 2);
    await query(app);
    expect(app.search.length, 1);
    allowed = false;
    await app.index.refresh(root.id);
    expect(app.index.folders[root.id]!.outcome, IndexOutcome.unauthorized);
    expect(app.search.length, 1);
    await app.close();
    app = await open();
    expect(app.index.folders[root.id]!.outcome, IndexOutcome.unauthorized);
    await app.index.remove(root.id);
    await query(app);
    expect(app.search.length, 0);
    expect(app.index.folders, isEmpty);
  });

  test(
    'startup rejects a newer database without resetting its schema or rows',
    () async {
      final newer = sqlite3.open(path);
      newer.execute(
        'CREATE TABLE preserved(id INTEGER); INSERT INTO preserved VALUES(17); PRAGMA user_version=99',
      );
      newer.close();
      await expectLater(
        open(),
        throwsA(
          isA<DatabaseException>().having(
            (e) => e.kind,
            'kind',
            DatabaseError.unsupportedSchema,
          ),
        ),
      );
      final db = sqlite3.open(path);
      addTearDown(db.close);
      expect(db.userVersion, 99);
      expect(db.select('SELECT id FROM preserved').single['id'], 17);
    },
  );

  test('failed coordinator setup closes the already opened database', () async {
    await expectLater(
      AppServices.open(
        databasePath: path,
        createCoordinator: (_) async => throw StateError('fixture'),
      ),
      throwsStateError,
    );
    final app = await open();
    expect(app.index.folders, isEmpty);
  });

  test('SAF display name is metadata, failed registration releases only its fresh claim', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final owners = <String>[], released = <String>[];
    String? pending;
    var failName = false;
    var busy = false;
    messenger.setMockMethodCallHandler(androidSafChannel, (call) async {
      final owner = call.arguments['owner'] as String?;
      switch (call.method) {
        case 'pick':
          pending = owner;
          owners.add(owner!);
          return 'content://com.android.externalstorage.documents/tree/opaque';
        case 'hasRead':
          return true;
        case 'folderName':
          if (failName) throw PlatformException(code: 'invalidRoot');
          return 'Device fixture';
        case 'prepareRemoval':
          pending = owner;
          return true;
        case 'pending':
          return pending == null
              ? null
              : {
                  'tree': 'content://com.android.externalstorage.documents/tree/opaque',
                  'owner': pending,
                  'token': '0' * 64,
                  'kind': 'add',
                };
        case 'settle':
          if (busy) throw PlatformException(code: 'busy');
          if (call.arguments['decision'] != 'keep') released.add(pending!);
          pending = null;
          return 'released';
        default:
          throw StateError('unexpected method');
      }
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(androidSafChannel, null),
    );
    const storage = AndroidStorageAccess();
    final app = await AppServices.open(
      databasePath: path,
      createCoordinator: (db) async => IndexingCoordinator.forFixture(
        db,
        IndexedPlatform.android,
        scanner,
        (tree, owner) => storage.hasPersistedRead(tree, owner: owner),
        storage: storage,
      ),
    );
    addTearDown(app.close);
    await app.index.add();
    final root = app.index.folders.values.single;
    expect(root.name, 'Device fixture');
    expect(root.files, 1);
    await app.index.add();
    expect(released, [owners[1]]);
    expect(owners.first, isNot(owners[1]));
    failName = true;
    busy = true;
    await app.index.add();
    expect(app.index.needsRelease, isTrue);
    await app.index.add();
    expect(owners.length, 3);
    busy = false;
    await app.index.retryRelease();
    expect(app.index.needsRelease, isFalse);
    expect(released, [owners[1], owners[2]]);
    await app.index.remove(root.id);
    expect(released.last, owners.first);
  });
}
