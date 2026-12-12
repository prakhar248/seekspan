import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/app/services/app_services.dart';
import 'package:seekspan/core/database/database_exception.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/features/indexing/application/indexing_coordinator.dart';
import 'package:seekspan/features/indexing/application/indexing_session.dart';
import 'package:seekspan/features/indexing/data/android/android_file_scanner.dart';
import 'package:seekspan/features/indexing/data/android/android_storage_access.dart';
import 'package:seekspan/features/indexing/data/indexed_root_repository.dart';
import 'package:seekspan/features/indexing/domain/indexed_root.dart';
import 'package:seekspan/features/search/data/local_search_repository.dart';
import 'package:sqlite3/sqlite3.dart';

const _tree = 'content://com.android.externalstorage.documents/tree/fixture';
const _owner = 'index-0123456789abcdef0123456789abcdef';
const _access = AndroidStorageAccess();

// Lose replies only after SQLite has finished the actual statement.
class _Roots extends IndexedRootRepository {
  _Roots(super.database);
  bool loseReply = false, unreadable = false;

  @override
  Future<IndexedRoot> create({
    required String displayName,
    required String locator,
    required IndexedPlatform platform,
    required DateTime createdAt,
    String? safOwner,
    IndexedRootStatus status = IndexedRootStatus.pending,
  }) async {
    final result = await super.create(
      displayName: displayName,
      locator: locator,
      platform: platform,
      createdAt: createdAt,
      safOwner: safOwner,
      status: status,
    );
    if (loseReply) throw StateError('lost insert reply');
    return result;
  }

  @override
  Future<bool> remove(String id) async {
    final result = await super.remove(id);
    if (loseReply) throw StateError('lost delete reply');
    return result;
  }

  @override
  Future<IndexedRoot?> forClaim(String tree, String owner) {
    if (unreadable) throw StateError('failed read');
    return super.forClaim(tree, owner);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late String path;
  late DatabaseService db;
  late _Roots roots;
  late IndexingCoordinator engine;
  final decisions = <String>[];
  String? pending;
  var kind = 'add', held = true, failRelease = false, picks = 0, checks = 0;
  Completer<void>? gate;
  Completer<String?>? picker;

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('seekspan-recovery-');
    path = dir.uri.resolve('fixture.db').toFilePath();
    addTearDown(() => dir.delete(recursive: true));
    decisions.clear();
    pending = null;
    gate = null;
    picker = null;
    held = true;
    kind = 'add';
    failRelease = false;
    picks = checks = 0;
    messenger.setMockMethodCallHandler(androidSafChannel, (call) async {
      final args = call.arguments as Map;
      switch (call.method) {
        case 'pending':
          checks++;
          await gate?.future;
          return pending == null
              ? null
              : {
                  'tree': _tree,
                  'owner': pending,
                  'kind': kind,
                  'token': 'a' * 64,
                };
        case 'pick':
          picks++;
          if (picker != null) return picker!.future;
          pending = args['owner'] as String;
          kind = 'add';
          return _tree;
        case 'prepareRemoval':
          kind = 'remove';
          pending = args['owner'] as String;
          return true;
        case 'settle':
          final decision = args['decision'] as String;
          decisions.add(decision);
          if (failRelease) throw PlatformException(code: 'releaseFailed');
          if (decision == 'release') held = false;
          pending = null;
          return held ? 'retained' : 'released';
        case 'hasRead':
          return held;
        case 'folderName':
          return 'Fixture';
        case 'start':
          return 'session';
        case 'next':
          return {
            'files': [
              {'name': 'historical.txt', 'uri': '$_tree/document/one'},
            ],
            'issues': [],
            'progress': [1, 1, 0, 0, 0],
            'status': 'complete',
          };
        default:
          throw StateError('unexpected call');
      }
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(androidSafChannel, null),
    );
  });

  Future<AppServices> open() async {
    final app = await AppServices.open(
      databasePath: path,
      createCoordinator: (worker) async {
        db = worker;
        roots = _Roots(worker);
        return engine = IndexingCoordinator.forFixture(
          worker,
          IndexedPlatform.android,
          const AndroidFileScanner(),
          (tree, owner) => _access.hasPersistedRead(tree, owner: owner),
          storage: _access,
          roots: roots,
        );
      },
    );
    addTearDown(app.close);
    return app;
  }

  Future<IndexedRoot> seed({String tree = _tree, String? owner = _owner}) =>
      roots.create(
        displayName: 'Fixture',
        locator: tree,
        platform: IndexedPlatform.android,
        createdAt: DateTime.utc(2026),
        safOwner: owner,
      );

  for (final operation in ['add', 'remove']) {
    for (final exists in [false, true]) {
      test(
        'restart interrupted $operation with root present = $exists',
        () async {
          final first = await open();
          if (exists) await seed();
          await first.close();
          pending = _owner;
          kind = operation;
          final app = await open();
          expect(app.index.folders.length, exists ? 1 : 0);
          expect(app.index.needsRelease, isFalse);
          expect(held, exists);
          await engine.reconcile();
          expect(decisions, [exists ? 'keep' : 'release']);
          expect(picks, 0);
        },
      );
    }
  }

  test('legacy ownerless tree protects a duplicate claim, unknown grant is untouched', () async {
    await open();
    expect(decisions, isEmpty);
    await seed(owner: null);
    pending = _owner;
    await engine.reconcile();
    expect(decisions, ['shared']);
    expect(held, isTrue);
  });

  test(
    'corrupt intent and conflicting owner do not authorize cleanup',
    () async {
      pending = 'malformed';
      final app = await open();
      expect(app.index.unresolved, isTrue);
      pending = _owner;
      await seed(tree: '${_tree}2');
      await app.index.retryRelease();
      expect(app.index.unresolved, isTrue);
      expect(decisions, isEmpty);
      expect(held, isTrue);
    },
  );

  test('failed initialization never consults native cleanup', () async {
    pending = _owner;
    sqlite3.open(path)
      ..userVersion = 99
      ..close();
    await expectLater(open(), throwsA(isA<DatabaseException>()));
    expect(checks, 0);
    expect(held, isTrue);
  });

  test(
    'lost insert and delete replies resolve by exact durable state',
    () async {
      final app = await open();
      roots.loseReply = true;
      await app.index.add();
      final id = app.index.folders.keys.single;
      expect(decisions, ['keep']);
      expect(held, isTrue);
      await app.index.remove(id);
      expect(app.index.folders, isEmpty);
      expect(decisions, ['keep', 'release']);
    },
  );

  test(
    'unreadable outcome defers cleanup and reloads committed root on retry',
    () async {
      final app = await open();
      roots
        ..loseReply = true
        ..unreadable = true;
      await app.index.add();
      expect(app.index.unresolved, isTrue);
      expect(decisions, isEmpty);
      await app.index.retryRelease();
      expect(decisions, isEmpty);
      roots.unreadable = false;
      await app.index.retryRelease();
      expect(app.index.needsRelease, isFalse);
      expect(app.index.folders, hasLength(1));
      expect(decisions, ['keep']);
    },
  );

  test('missing read after restart preserves the entire publication without picking', () async {
    final first = await open();
    await first.index.add();
    final folder = first.index.folders.values.single;
    final before = await db.select('SELECT * FROM files');
    expect(before, hasLength(1));
    await first.close();
    held = false;
    final app = await open();
    expect(app.index.folders[folder.id]!.outcome, IndexOutcome.unauthorized);
    await app.index.refresh(folder.id);
    expect(await db.select('SELECT * FROM files'), before);
    expect(
      (await LocalSearchRepository(db).search('historical')).results,
      hasLength(1),
    );
    expect(picks, 1);
  });

  test('committed removal invalidates scoped search even when release fails across restart', () async {
    final first = await open();
    await first.index.add();
    final id = first.index.folders.keys.single;
    first.search.filterRoot(id);
    failRelease = true;
    await first.index.remove(id);
    expect(first.search.scope.rootId, isNull);
    expect(first.index.folders, isEmpty);
    expect(first.index.needsRelease, isTrue);
    expect(held, isTrue);
    await first.close();
    final app = await open();
    expect(app.index.needsRelease, isTrue);
    failRelease = false;
    await app.index.retryRelease();
    expect(app.index.needsRelease, isFalse);
    expect(held, isFalse);
    expect(decisions, ['keep', 'release', 'release', 'release']);
  });

  test('delete rollback keeps registered claim and search scope', () async {
    final app = await open();
    final root = await seed();
    app.search.filterRoot(root.id);
    await db.execute(
      "CREATE TRIGGER stop BEFORE DELETE ON indexed_roots BEGIN SELECT RAISE(ABORT,'stop'); END",
    );
    await expectLater(
      engine.remove(root.id),
      throwsA(isA<DatabaseException>()),
    );
    expect(await roots.getById(root.id), isNotNull);
    expect(app.search.scope.rootId, root.id);
    expect(decisions, ['keep']);
    expect(held, isTrue);
  });

  test(
    'a failed summary load cannot trigger cleanup or hold the worker',
    () async {
      final app = await open();
      await seed(tree: '${_tree}2', owner: null);
      await db.execute(
        'UPDATE indexed_roots SET created_at = 9223372036854775807',
      );
      await app.close();
      pending = _owner;
      checks = 0;
      await expectLater(open(), throwsRangeError);
      expect(checks, 0);
      expect(decisions, isEmpty);
      final reopened = await DatabaseService.open(databasePath: path);
      await reopened.close();
    },
  );

  test('an open picker rejects overlapping recovery and closes safely on cancellation', () async {
    final app = await open();
    picker = Completer<String?>();
    final picking = app.index.add();
    try {
      await expectLater(engine.reconcile(), throwsA(IndexOutcome.busy));
      await expectLater(engine.pickAndroid(null), throwsA(IndexOutcome.busy));
      expect(picks, 1);
    } finally {
      final closing = app.close();
      picker!.complete(null);
      await Future.wait([closing, picking]);
    }
    expect(decisions, isEmpty);
  });

  test(
    'reconciliation reserves the shared slot and shutdown waits for it',
    () async {
      final app = await open();
      pending = _owner;
      gate = Completer<void>();
      final active = engine.reconcile();
      try {
        await expectLater(engine.pickAndroid(null), throwsA(IndexOutcome.busy));
        await expectLater(engine.remove('one'), throwsA(IndexOutcome.busy));
        expect((await engine.refresh('one').result).outcome, IndexOutcome.busy);
        await expectLater(engine.reconcile(), throwsA(IndexOutcome.busy));
        expect(picks, 0);
      } finally {
        final closing = app.close();
        gate!.complete();
        await closing;
      }
      expect(await active, SafRelease.released);
      expect(decisions, ['release']);
    },
  );
}
