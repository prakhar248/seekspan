import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:seekspan/core/database/database_exception.dart';
import 'package:seekspan/core/database/database_schema.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/features/indexing/application/indexing_coordinator.dart';
import 'package:seekspan/features/indexing/application/indexing_session.dart';
import 'package:seekspan/features/indexing/data/index_run_repository.dart';
import 'package:seekspan/features/indexing/data/indexed_root_repository.dart';
import 'package:seekspan/features/indexing/domain/file_scanner.dart';
import 'package:seekspan/features/indexing/domain/indexed_root.dart';
import 'package:seekspan/features/indexing/domain/scanned_file.dart';
import 'package:seekspan/features/indexing/domain/scan_event.dart';
import 'package:seekspan/features/indexing/domain/scan_summary.dart';

ScannedFile _file(String locator, {int? size}) => ScannedFile(
  name: '雪.txt',
  extension: 'txt',
  locator: locator,
  relativePath: 'nested/雪.txt',
  sizeBytes: size,
);
ScanProgress _progress(int n) =>
    ScanProgress(filesDiscovered: n, directoriesVisited: 2);

class _Scanner implements FileScanner {
  List<List<ScannedFile>> pages = [
    [_file('keep'), _file('old')],
  ];
  ScanStatus status = ScanStatus.complete;
  ScanIssue? terminal;
  ScanProgress? finalProgress;
  bool throwInStream = false;
  int pulled = 0;
  @override
  ScanSession scan(String _) => _Scan(this);
}

class _Scan implements ScanSession {
  _Scan(this.fixture);
  final _Scanner fixture;
  final done = Completer<ScanSummary>();
  @override
  Future<ScanSummary> get summary => done.future;
  @override
  Stream<ScanBatch> get batches async* {
    var count = 0;
    for (final page in fixture.pages) {
      if (done.isCompleted) return;
      fixture.pulled++;
      count += page.length;
      yield ScanBatch(files: page, issues: [], progress: _progress(count));
    }
    if (fixture.throwInStream) throw StateError('synthetic');
    if (!done.isCompleted) {
      done.complete(
        ScanSummary(
          fixture.status,
          fixture.finalProgress ?? _progress(count),
          terminalIssue: fixture.terminal,
        ),
      );
    }
  }

  @override
  Future<ScanSummary> cancel() {
    if (!done.isCompleted) {
      done.complete(const ScanSummary(ScanStatus.cancelled, ScanProgress()));
    }
    return summary;
  }
}

class _ControlledRuns extends IndexRunRepository {
  _ControlledRuns(super.database);
  Future<void> Function()? afterStage;
  Future<void> Function()? afterCommit;
  void Function()? onPublishSubmitted;
  @override
  Future<void> stage(String id, List<ScannedFile> files) async {
    await super.stage(id, files);
    await afterStage?.call();
  }

  @override
  Future<IndexResult> publish(String id, int count) async {
    final reply = super.publish(id, count);
    onPublishSubmitted?.call();
    final result = await reply;
    await afterCommit?.call();
    return result;
  }
}

void main() {
  late String path;
  late DatabaseService db;
  late IndexingCoordinator engine;
  late _ControlledRuns runs;
  late IndexedRoot root;
  late _Scanner scanner;
  late bool allowed;
  Future<void> open() async {
    db = await DatabaseService.open(databasePath: path);
    addTearDown(db.close);
    runs = _ControlledRuns(db);
    engine = IndexingCoordinator.forFixture(
      db,
      IndexedPlatform.windows,
      scanner,
      (_, _) async => allowed,
      runs: runs,
    );
    addTearDown(engine.dispose);
  }

  Future<List<DatabaseRow>> snapshot() =>
      db.select('SELECT * FROM files ORDER BY locator');
  Future<Object?> stamp() async =>
      (await IndexedRootRepository(db).getById(root.id))!.lastIndexedAt;
  Future<IndexResult> refresh() => engine.refresh(root.id).result;
  setUp(() async {
    final temp = await Directory.systemTemp.createTemp('seekspan-transaction-');
    addTearDown(() => temp.delete(recursive: true));
    path = temp.uri.resolve('seekspan.db').toFilePath();
    scanner = _Scanner();
    allowed = true;
    await open();
    root = await engine.registerWindows('fixture', 'Synthetic');
  });
  test(
    'first publication, mixed refresh, null metadata, stable IDs and reopen',
    () async {
      expect((await refresh()).counts, (
        inserted: 2,
        updated: 0,
        removed: 0,
        unchanged: 0,
      ));
      final before = await snapshot();
      expect(before.first['name'], '雪.txt');
      expect(before.first['size_bytes'], isNull);
      expect(before.first['relative_path'], 'nested/雪.txt');
      expect(before.first['modified_at'], isNull);
      expect((await refresh()).counts, (
        inserted: 0,
        updated: 0,
        removed: 0,
        unchanged: 2,
      ));
      expect(await snapshot(), before);
      scanner.pages = [
        [_file('keep', size: 0)],
        [_file('new')],
      ];
      expect((await refresh()).counts, (
        inserted: 1,
        updated: 1,
        removed: 1,
        unchanged: 0,
      ));
      final after = await snapshot();
      expect(after.first['id'], before.first['id']);
      expect(after.first['size_bytes'], 0);
      await engine.dispose();
      await db.close();
      await open();
      expect(await snapshot(), after);
    },
  );
  test('successful empty tree deletes only its own published files', () async {
    await refresh();
    final other = await engine.registerWindows('fixture/nested', 'Overlap');
    await expectLater(
      engine.registerWindows('fixture', 'Duplicate'),
      throwsA(isA<DatabaseException>()),
    );
    expect((await engine.refresh(other.id).result).counts?.inserted, 2);
    scanner.pages = [[]];
    expect((await refresh()).counts?.removed, 2);
    expect((await snapshot()).map((r) => r['root_id']), everyElement(other.id));
    expect(await engine.remove(root.id), isTrue);
    expect(await snapshot(), hasLength(2));
  });
  for (final (label, outcome) in [
    ('subtree', IndexOutcome.incomplete),
    ('root', IndexOutcome.rootFailed),
    ('revocation', IndexOutcome.unauthorized),
    ('final access check', IndexOutcome.unauthorized),
    ('malformed file', IndexOutcome.invalidScan),
    ('bad summary', IndexOutcome.invalidScan),
    ('terminal issue on success', IndexOutcome.invalidScan),
    ('stream error', IndexOutcome.scannerFailure),
    ('duplicate locator', IndexOutcome.databaseFailure),
    ('stage rollback', IndexOutcome.databaseFailure),
    ('publication rollback', IndexOutcome.databaseFailure),
  ]) {
    test(
      '$label preserves every published column and success timestamp',
      () async {
        await refresh();
        final before = await snapshot(), time = await stamp();
        scanner.pages = [
          [_file('new')],
          [_file('other')],
        ];
        switch (label) {
          case 'subtree':
            scanner.status = ScanStatus.incomplete;
          case 'root':
            scanner.status = ScanStatus.rootFailed;
          case 'revocation':
            scanner.status = ScanStatus.incomplete;
            scanner.terminal = const ScanIssue(
              ScanOperation.enumerateDirectory,
              ScanIssueKind.accessDenied,
            );
          case 'final access check':
            runs.afterStage = () async {
              allowed = false;
            };
          case 'malformed file':
            scanner.pages.last = [_file('', size: -1)];
          case 'bad summary':
            scanner.finalProgress = _progress(0);
          case 'terminal issue on success':
            scanner.terminal = const ScanIssue(
              ScanOperation.worker,
              ScanIssueKind.ioFailure,
            );
          case 'stream error':
            scanner.throwInStream = true;
          case 'duplicate locator':
            scanner.pages.last = scanner.pages.first;
          case 'stage rollback':
            await db.execute(
              "CREATE TRIGGER injected BEFORE INSERT ON staged_files WHEN NEW.locator='other' BEGIN SELECT RAISE(ABORT,'fixture'); END",
            );
          case 'publication rollback':
            await db.execute(
              "CREATE TRIGGER injected BEFORE UPDATE OF last_indexed_at ON indexed_roots BEGIN SELECT RAISE(ABORT,'fixture'); END",
            );
        }
        expect((await refresh()).outcome, outcome);
        expect(await snapshot(), before);
        expect(await stamp(), time);
        expect(await db.select('SELECT * FROM staged_files'), isEmpty);
      },
    );
  }
  test('paused staging applies backpressure, hides staged rows and rejects concurrent operations', () async {
    await refresh();
    final before = await snapshot(), time = await stamp();
    scanner.pages = [
      [_file('new')],
      [_file('other')],
    ];
    scanner.pulled = 0;
    final entered = Completer<void>(), release = Completer<void>();
    runs.afterStage = () async {
      entered.complete();
      await release.future;
    };
    final session = engine.refresh(root.id);
    await entered.future;
    try {
      expect(scanner.pulled, 1);
      expect(
        (await db.select('SELECT locator FROM staged_files')).single['locator'],
        'new',
      );
      expect(await snapshot(), before);
      expect((await refresh()).outcome, IndexOutcome.busy);
      expect(
        (await engine.refresh('different-root').result).outcome,
        IndexOutcome.busy,
      );
      await expectLater(engine.remove(root.id), throwsA(IndexOutcome.busy));
      unawaited(session.cancel());
    } finally {
      release.complete();
    }
    expect((await session.result).outcome, IndexOutcome.cancelled);
    expect(await snapshot(), before);
    expect(await stamp(), time);
  });
  for (final phase in [IndexPhase.checkingAccess, IndexPhase.publishing]) {
    test('cancel at ${phase.name}', () async {
      final session = engine.refresh(root.id);
      session.progress.addListener(() {
        if (session.progress.value.phase == phase) unawaited(session.cancel());
      });
      final expected = phase == IndexPhase.publishing
          ? IndexOutcome.success
          : IndexOutcome.cancelled;
      expect((await session.result).outcome, expected);
      expect((await session.cancel()).outcome, expected);
      expect(
        await snapshot(),
        hasLength(expected == IndexOutcome.success ? 2 : 0),
      );
    });
  }
  test(
    'disposal waits for in-flight staging and rejects future work',
    () async {
      final entered = Completer<void>(), release = Completer<void>();
      runs.afterStage = () async {
        entered.complete();
        await release.future;
      };
      final session = engine.refresh(root.id);
      await entered.future;
      final disposing = engine.dispose();
      release.complete();
      await disposing;
      expect((await session.result).outcome, IndexOutcome.cancelled);
      expect((await refresh()).outcome, IndexOutcome.disposed);
      expect(await db.select('SELECT * FROM staged_files'), isEmpty);
    },
  );
  test(
    'worker failure during staging recovers once and preserves prior success',
    () async {
      await refresh();
      final before = await snapshot(), time = await stamp();
      runs.afterStage = () async {
        await db.execute('BEGIN IMMEDIATE');
      };
      final failed = await refresh();
      expect(failed.outcome, IndexOutcome.databaseFailure);
      for (var i = 0; i < 2; i++) {
        await db.close();
        await open();
        expect(
          (await runs.lookup(failed.runId))!.outcome,
          IndexOutcome.interrupted,
        );
        expect(await snapshot(), before);
        expect(await stamp(), time);
        expect(await db.select('SELECT * FROM staged_files'), isEmpty);
      }
    },
  );
  test(
    'cancel with a submitted publication returns its rollback outcome',
    () async {
      await refresh();
      final before = await snapshot(), lastSuccess = await stamp();
      scanner.pages = [
        [_file('replacement')],
      ];
      await db.execute(
        "CREATE TRIGGER review_abort BEFORE UPDATE OF last_indexed_at ON indexed_roots BEGIN SELECT RAISE(ABORT,'fixture'); END",
      );
      late IndexSession session;
      late Future<IndexResult> cancellation;
      runs.onPublishSubmitted = () {
        cancellation = session.cancel();
      };
      session = engine.refresh(root.id);
      final result = await session.result;
      expect(await cancellation, same(result));
      expect(result.outcome, IndexOutcome.databaseFailure);
      expect((await runs.lookup(result.runId))!.outcome, result.outcome);
      expect(await snapshot(), before);
      expect(await stamp(), lastSuccess);
    },
  );

  test('a second worker cannot recover a live run', () async {
    await refresh();
    final prior = await snapshot();
    final staged = Completer<void>(), resume = Completer<void>();
    scanner.pages = [
      [_file('waiting')],
    ];
    runs.afterStage = () async {
      staged.complete();
      await resume.future;
    };
    final owner = engine.refresh(root.id);
    await staged.future;
    try {
      expect(
        (await db.select('PRAGMA locking_mode')).single.values.single,
        'exclusive',
      );
      await expectLater(
        DatabaseService.open(databasePath: path),
        throwsA(
          isA<DatabaseException>().having(
            (e) => (e.sqliteCode ?? 0) & 255,
            'SQLite BUSY or LOCKED',
            isIn([5, 6]),
          ),
        ),
      );
      expect(
        (await db.select('SELECT status FROM index_runs WHERE id=?', [
          owner.runId,
        ])).single['status'],
        'running',
      );
      expect(
        (await db.select('SELECT run_id,locator FROM staged_files')).single,
        {'run_id': owner.runId, 'locator': 'waiting'},
      );
      expect(await snapshot(), prior);
    } finally {
      resume.complete();
    }
    expect((await owner.result).outcome, IndexOutcome.success);
    expect((await snapshot()).single['locator'], 'waiting');
  });
  test('cancel after commit and lost reply resolves success on a read-only connection', () async {
    final committed = Completer<void>(), dropReply = Completer<void>();
    runs.afterCommit = () async {
      await db.execute('PRAGMA query_only=ON');
      committed.complete();
      await dropReply.future;
      throw StateError('Injected lost acknowledgement');
    };
    final session = engine.refresh(root.id);
    await committed.future;
    final cancellation = session.cancel();
    try {
      expect(session.progress.value.phase, IndexPhase.publishing);
      expect((await runs.lookup(session.runId))!.outcome, IndexOutcome.success);
    } finally {
      dropReply.complete();
    }
    final result = await cancellation;
    expect(result.outcome, IndexOutcome.success);
    expect(result.counts, (inserted: 2, updated: 0, removed: 0, unchanged: 0));
    expect(await session.result, same(result));
    expect(await snapshot(), hasLength(2));
  });

  test('lost acknowledgement after commit resolves durable success after worker exit', () async {
    runs.afterCommit = () async {
      await db.execute('BEGIN IMMEDIATE');
    };
    final result = await refresh();
    expect(result.outcome, IndexOutcome.success);
    expect(result.counts?.inserted, 2);
    await open();
    expect((await runs.lookup(result.runId))!.counts, result.counts);
    expect(await snapshot(), hasLength(2));
  });

  for (final conflict in [false, true]) {
    test(
      'v1 migration preserves IDs and data (injected DDL conflict=$conflict)',
      () async {
        await db.close();
        final legacyPath = '$path-v1';
        final legacy = sqlite3.open(legacyPath);
        legacy.execute(createIndexedRoots);
        legacy.execute(createFiles);
        legacy.execute(createFilesRootIdIndex);
        legacy.execute(
          "INSERT INTO indexed_roots VALUES('r','fixture','synthetic','windows',1,2,'indexed')",
        );
        legacy.execute(
          "INSERT INTO files(id,root_id,name,extension,locator,indexed_at) VALUES('f','r','x','','opaque',2)",
        );
        if (conflict) legacy.execute('CREATE TABLE staged_files(marker TEXT)');
        legacy.execute('PRAGMA user_version=1');
        legacy.close();
        if (conflict) {
          await expectLater(
            DatabaseService.open(databasePath: legacyPath),
            throwsA(isA<DatabaseException>()),
          );
          final stored = sqlite3.open(legacyPath);
          addTearDown(stored.close);
          expect(stored.select('PRAGMA user_version').single.values.single, 1);
          expect(stored.select('SELECT id FROM files').single['id'], 'f');
          expect(
            stored
                .select('PRAGMA table_info(indexed_roots)')
                .map((r) => r['name']),
            isNot(contains('saf_owner')),
          );
        } else {
          final d = await DatabaseService.open(databasePath: legacyPath);
          addTearDown(d.close);
          expect(
            (await d.select('SELECT id,root_id,locator FROM files')).single,
            {'id': 'f', 'root_id': 'r', 'locator': 'opaque'},
          );
          expect(
            (await d.select('SELECT last_indexed_at FROM indexed_roots'))
                .single['last_indexed_at'],
            2,
          );
        }
      },
    );
  }
}
