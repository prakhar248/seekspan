import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/database/database_exception.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/features/indexing/data/indexed_file_repository.dart';
import 'package:seekspan/features/indexing/data/indexed_root_repository.dart';
import 'package:seekspan/features/indexing/domain/indexed_file.dart';
import 'package:seekspan/features/indexing/domain/indexed_root.dart';
import 'package:sqlite3/sqlite3.dart';

final _indexedAt = DateTime.utc(2026, 1, 2, 3, 4, 5, 6);

IndexedFileMetadata _file({
  String name = 'fixture.TXT',
  String extension = '.TXT',
  String locator = 'synthetic:fixture',
  int? sizeBytes,
  String? relativePath,
  DateTime? modifiedAt,
  String? mimeType,
}) => IndexedFileMetadata(
  name: name,
  extension: extension,
  locator: locator,
  indexedAt: _indexedAt,
  sizeBytes: sizeBytes,
  relativePath: relativePath,
  modifiedAt: modifiedAt,
  mimeType: mimeType,
);

TypeMatcher<DatabaseException> _error(DatabaseError kind) =>
    isA<DatabaseException>().having((error) => error.kind, 'kind', kind);

void main() {
  late Directory temp;
  late String path;
  late DatabaseService database;
  late IndexedRootRepository roots;
  late IndexedFileRepository files;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('seekspan-test-');
    path = temp.uri.resolve('seekspan.db').toFilePath();
    addTearDown(() => temp.delete(recursive: true));
  });

  Future<void> openDatabase() async {
    database = await DatabaseService.open(databasePath: path);
    addTearDown(database.close);
    roots = IndexedRootRepository(database);
    files = IndexedFileRepository(database);
  }

  Future<IndexedRoot> createRoot({
    String locator = 'synthetic:root',
    IndexedPlatform platform = IndexedPlatform.windows,
  }) => roots.create(
    displayName: 'Fixture root',
    locator: locator,
    platform: platform,
    createdAt: _indexedAt.toLocal(),
  );

  test(
    'index request waits for the bounded backlog without replaying a write',
    () async {
      await openDatabase();
      final reads = Future.wait([
        for (var i = 0; i < 64; i++) database.select('SELECT 1'),
      ]);
      final admitted = database.admitIndexRequest(() => createRoot());
      await reads;
      expect((await admitted).id, isNotEmpty);
      expect(await roots.list(), hasLength(1));
    },
  );

  test('creates a real file with version 7 tables and indexes', () async {
    expect(File(path).existsSync(), isFalse);
    await openDatabase();
    expect(File(path).existsSync(), isTrue);
    expect(database.capabilities.schemaVersion, 7);
    expect(await database.select('PRAGMA user_version'), [
      {'user_version': 7},
    ]);
    expect(
      await database.select(
        "SELECT name FROM main.sqlite_schema WHERE type = 'table' ORDER BY name",
      ),
      [
        {'name': 'files'},
        {'name': 'index_runs'},
        {'name': 'indexed_roots'},
        {'name': 'local_certificate'},
        {'name': 'ocr_folders'},
        {'name': 'ocr_fts'},
        {'name': 'ocr_fts_config'},
        {'name': 'ocr_fts_data'},
        {'name': 'ocr_fts_docsize'},
        {'name': 'ocr_fts_idx'},
        {'name': 'ocr_items'},
        {'name': 'ocr_settings'},
        {'name': 'peer_root_grants'},
        {'name': 'peer_trust'},
        {'name': 'sharing_state'},
        {'name': 'sqlite_sequence'},
        {'name': 'staged_files'},
      ],
    );
    expect(
      await database.select(
        "SELECT name FROM main.sqlite_schema WHERE name = 'files_by_root_and_id'",
      ),
      [
        {'name': 'files_by_root_and_id'},
      ],
    );
  });

  test('configures foreign keys, busy timeout and durable WAL', () async {
    await openDatabase();
    expect(database.capabilities.journalMode, 'wal');
    expect(await database.select('PRAGMA busy_timeout'), [
      {'timeout': 3000},
    ]);
    expect(await database.select('PRAGMA synchronous'), [
      {'synchronous': 2},
    ]);
    expect(await database.select('PRAGMA foreign_keys'), [
      {'foreign_keys': 1},
    ]);
    await expectLater(
      files.insert('missing-root', _file()),
      throwsA(
        _error(DatabaseError.constraintViolation)
            .having((error) => error.sqliteCode, 'SQLite FK code', 787),
      ),
    );
    expect(await files.count(), 0);
  });

  test('registers and retrieves a root with UTC timestamps', () async {
    await openDatabase();
    final root = await createRoot();
    expect(root.id, matches(r'^[0-9a-f]{32}$'));
    final saved = (await roots.getById(root.id))!;
    expect(saved.displayName, 'Fixture root');
    expect(saved.locator, 'synthetic:root');
    expect(saved.platform, IndexedPlatform.windows);
    expect(saved.createdAt, _indexedAt);
    expect(saved.createdAt.isUtc, isTrue);
    expect(saved.lastIndexedAt, isNull);
    expect(saved.status, IndexedRootStatus.pending);
    expect(await roots.getById('missing'), isNull);
  });

  test(
    'updates root metadata and can clear its last-indexed timestamp',
    () async {
      await openDatabase();
      final root = await createRoot();
      final updated = await roots.update(
        id: root.id,
        displayName: 'Renamed root',
        status: IndexedRootStatus.indexed,
        lastIndexedAt: _indexedAt.toLocal(),
      );
      expect(updated!.id, root.id);
      expect(updated.displayName, 'Renamed root');
      expect(updated.status, IndexedRootStatus.indexed);
      expect(updated.lastIndexedAt, _indexedAt);
      expect(updated.lastIndexedAt!.isUtc, isTrue);
      expect(updated.locator, root.locator);
      expect(updated.createdAt, root.createdAt);

      final cleared = await roots.update(
        id: root.id,
        displayName: 'Renamed root',
        status: IndexedRootStatus.inaccessible,
        lastIndexedAt: null,
      );
      expect(cleared!.lastIndexedAt, isNull);
      expect(cleared.status, IndexedRootStatus.inaccessible);
    },
  );

  test('inserts, retrieves and deletes file metadata', () async {
    await openDatabase();
    final root = await createRoot();
    final file = await files.insert(
      root.id,
      _file(
        extension: ' .TXT ',
        sizeBytes: 512,
        relativePath: 'fixtures/fixture.TXT',
        modifiedAt: _indexedAt.toLocal(),
        mimeType: 'text/plain',
      ),
    );
    final saved = (await files.getById(file.id))!;
    expect(saved.id, matches(r'^[0-9a-f]{32}$'));
    expect(saved.rootId, root.id);
    expect(saved.metadata.name, 'fixture.TXT');
    expect(saved.metadata.extension, 'txt');
    expect(saved.metadata.locator, 'synthetic:fixture');
    expect(saved.metadata.sizeBytes, 512);
    expect(saved.metadata.relativePath, 'fixtures/fixture.TXT');
    expect(saved.metadata.modifiedAt, _indexedAt);
    expect(saved.metadata.indexedAt, _indexedAt);
    expect(saved.metadata.mimeType, 'text/plain');
    expect(await files.delete(file.id), isTrue);
    expect(await files.delete(file.id), isFalse);
    expect(await files.getById(file.id), isNull);
    expect((await roots.getById(root.id))!.id, root.id);
  });

  test(
    'rejects duplicate roots and duplicate file locators in a root',
    () async {
      await openDatabase();
      final root = await createRoot();
      await expectLater(
        createRoot(),
        throwsA(_error(DatabaseError.constraintViolation)),
      );
      final android = await createRoot(platform: IndexedPlatform.android);
      expect(android.id, isNot(root.id));

      await files.insert(root.id, _file());
      await expectLater(
        files.insert(root.id, _file(name: 'renamed.txt')),
        throwsA(_error(DatabaseError.constraintViolation)),
      );
      final distinct = await files.insert(
        root.id,
        _file(locator: 'synthetic:other'),
      );
      expect(distinct.metadata.name, 'fixture.TXT');
      expect(await files.count(rootId: root.id), 2);
    },
  );

  test('upsert and explicit update preserve existing file IDs', () async {
    await openDatabase();
    final root = await createRoot();
    final first = await files.upsert(root.id, _file());
    final second = await files.upsert(
      root.id,
      _file(name: 'changed.txt', sizeBytes: 8),
    );
    expect(second.id, first.id);
    expect(second.metadata.name, 'changed.txt');

    final updated = await files.update(
      second.id,
      _file(name: 'new.txt', locator: 'synthetic:new'),
    );
    expect(updated!.id, first.id);
    expect(updated.metadata.locator, 'synthetic:new');
    expect(updated.metadata.sizeBytes, isNull);
    expect((await files.getById(first.id))!.metadata.name, 'new.txt');
    expect(await files.count(), 1);
    expect(await files.update('missing', _file()), isNull);
  });

  test('supports identical filenames and locators across roots', () async {
    await openDatabase();
    final first = await createRoot();
    final second = await createRoot(locator: 'synthetic:other-root');
    final a = await files.insert(first.id, _file());
    final b = await files.insert(second.id, _file());
    expect(a.id, isNot(b.id));
    expect(a.metadata.name, b.metadata.name);
    expect((await files.listByRoot(first.id)).single.id, a.id);
    expect((await files.listByRoot(second.id)).single.id, b.id);
    expect(await files.count(), 2);
    expect(await files.count(rootId: second.id), 1);
  });

  test('round-trips Unicode names and opaque URI locators verbatim', () async {
    await openDatabase();
    const rootLocator = 'content://synthetic.provider/tree/資料%2F🎵';
    const name = "Résumé 你好 '🎵' _%.ΤΧΤ";
    const locator = 'content://synthetic.provider/document/資料%2F🎵';
    final root = await createRoot(
      locator: rootLocator,
      platform: IndexedPlatform.android,
    );
    final file = await files.insert(
      root.id,
      _file(name: name, locator: locator, extension: '.ΤΧΤ'),
    );
    expect((await roots.getById(root.id))!.locator, rootLocator);
    final saved = (await files.getById(file.id))!;
    expect(saved.metadata.name, name);
    expect(saved.metadata.locator, locator);
    expect(saved.metadata.extension, 'τχτ');
  });

  test('distinguishes unknown metadata from zero size and the epoch', () async {
    await openDatabase();
    final root = await createRoot();
    final unknown = await files.insert(root.id, _file(extension: ''));
    final empty = await files.insert(
      root.id,
      _file(
        locator: 'synthetic:empty',
        sizeBytes: 0,
        modifiedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      ),
    );
    expect(unknown.metadata.extension, '');
    expect(unknown.metadata.sizeBytes, isNull);
    expect(unknown.metadata.modifiedAt, isNull);
    expect(unknown.metadata.relativePath, isNull);
    expect(unknown.metadata.mimeType, isNull);
    expect(empty.metadata.sizeBytes, 0);
    expect(empty.metadata.modifiedAt!.millisecondsSinceEpoch, 0);
  });

  test('commits a batch and preserves IDs when the batch is retried', () async {
    await openDatabase();
    final root = await createRoot();
    final existing = await files.insert(root.id, _file());
    final batch = [
      _file(name: 'updated.txt'),
      _file(locator: 'synthetic:second'),
      _file(locator: 'synthetic:third'),
    ];
    await files.upsertBatch(root.id, batch);
    final ids = (await files.listByRoot(root.id)).map((file) => file.id);
    await files.upsertBatch(root.id, batch);
    expect(await files.count(), 3);
    expect(
      (await files.listByRoot(root.id)).map((file) => file.id),
      orderedEquals(ids),
    );
    expect((await files.getById(existing.id))!.metadata.name, 'updated.txt');
  });

  test(
    'rolls back both updates and inserts after a later batch item fails',
    () async {
      await openDatabase();
      final root = await createRoot();
      final existing = await files.insert(root.id, _file());
      await expectLater(
        files.upsertBatch(root.id, [
          _file(name: 'must roll back.txt'),
          _file(locator: 'synthetic:must-roll-back'),
          _file(locator: 'synthetic:invalid', sizeBytes: -1),
        ]),
        throwsA(_error(DatabaseError.constraintViolation)),
      );
      expect(await files.count(), 1);
      expect((await files.getById(existing.id))!.metadata.name, 'fixture.TXT');
      await files.upsertBatch(root.id, [_file(locator: 'synthetic:valid')]);
      expect(await files.count(), 2);
    },
  );

  test('bounds batch length before making any changes', () async {
    await openDatabase();
    final root = await createRoot();
    await expectLater(
      files.upsertBatch(
        root.id,
        List.filled(DatabaseService.maxBatchSize + 1, _file()),
      ),
      throwsA(_error(DatabaseError.invalidInput)),
    );
    await files.upsertBatch(root.id, const []);
    expect(await files.count(), 0);
  });

  test(
    'root removal cascades only to that root and leaves files on disk',
    () async {
      await openDatabase();
      final fixture = await File(temp.uri.resolve('synthetic.txt').toFilePath())
          .writeAsString('synthetic content');
      final removed = await createRoot(locator: temp.path);
      final retained = await createRoot(locator: 'synthetic:second-root');
      final removedFile = await files.insert(
        removed.id,
        _file(locator: fixture.path),
      );
      final retainedFile = await files.insert(retained.id, _file());

      expect(await roots.remove(removed.id), isTrue);
      expect(await roots.remove(removed.id), isFalse);
      expect(await roots.getById(removed.id), isNull);
      expect(await files.getById(removedFile.id), isNull);
      expect((await files.getById(retainedFile.id))!.rootId, retained.id);
      expect(await fixture.readAsString(), 'synthetic content');
    },
  );

  test('persists roots and files across close and reopen', () async {
    await openDatabase();
    final root = await createRoot();
    final file = await files.insert(root.id, _file());
    await database.close();

    await openDatabase();
    expect((await roots.getById(root.id))!.id, root.id);
    expect((await files.getById(file.id))!.rootId, root.id);
  });

  test('uses bounded keyset pagination with no overlap', () async {
    await openDatabase();
    final root = await createRoot();
    final other = await createRoot(locator: 'synthetic:other');
    await files.upsertBatch(root.id, [
      for (var i = 0; i < 5; i++) _file(locator: 'synthetic:file-$i'),
    ]);
    await files.insert(other.id, _file());

    final rootPage = await roots.list(limit: 1);
    final secondRoot = await roots.list(limit: 1, afterId: rootPage.single.id);
    expect({rootPage.single.id, secondRoot.single.id}, {root.id, other.id});

    final first = await files.listByRoot(root.id, limit: 2);
    final second = await files.listByRoot(
      root.id,
      limit: 2,
      afterId: first.last.id,
    );
    final last = await files.listByRoot(
      root.id,
      limit: 2,
      afterId: second.last.id,
    );
    final ids = [...first, ...second, ...last].map((file) => file.id).toList();
    expect([first.length, second.length, last.length], [2, 2, 1]);
    expect(ids.toSet(), hasLength(5));
    expect(ids, orderedEquals([...ids]..sort()));
    expect(await files.listByRoot(root.id, afterId: last.single.id), isEmpty);
    await expectLater(
      roots.list(limit: 0),
      throwsA(_error(DatabaseError.invalidInput)),
    );
    await expectLater(
      files.listByRoot(root.id, limit: DatabaseService.maxPageSize + 1),
      throwsA(_error(DatabaseError.invalidInput)),
    );
  });

  test('returns structured errors without exposing paths or SQL', () async {
    await openDatabase();
    final root = await createRoot();
    await expectLater(
      files.insert(root.id, _file(name: ' ')),
      throwsA(_error(DatabaseError.constraintViolation)),
    );
    await expectLater(
      database.execute(
        'UPDATE indexed_roots SET platform = ?, status = ? WHERE id = ?',
        ['synthetic:private-platform', 'unknown', root.id],
      ),
      throwsA(_error(DatabaseError.constraintViolation)),
    );
    await expectLater(
      database.select('SELECT * FROM synthetic_private_name'),
      throwsA(
        _error(DatabaseError.sqliteFailure).having(
          (error) => error.toString(),
          'description',
          isNot(contains('synthetic_private_name')),
        ),
      ),
    );
    await expectLater(
      DatabaseService.open(databasePath: 'relative.db'),
      throwsA(_error(DatabaseError.invalidInput)),
    );
    final missingParent = temp.uri
        .resolve('missing/private-path.db')
        .toFilePath();
    await expectLater(
      DatabaseService.open(databasePath: missingParent),
      throwsA(
        _error(DatabaseError.storageUnavailable).having(
          (error) => error.toString(),
          'description',
          isNot(contains('private-path')),
        ),
      ),
    );
    expect(await files.count(), 0);
  });

  test(
    'rejects a newer database without changing its schema or data',
    () async {
      final fixture = sqlite3.open(path);
      fixture.execute('CREATE TABLE marker (value TEXT)');
      fixture.execute('INSERT INTO marker VALUES (?)', ['keep']);
      fixture.execute('PRAGMA user_version = 8');
      fixture.close();
      await expectLater(
        DatabaseService.open(databasePath: path),
        throwsA(_error(DatabaseError.unsupportedSchema)),
      );

      final reopened = sqlite3.open(path);
      addTearDown(reopened.close);
      expect(
        reopened.select('SELECT value FROM marker').single['value'],
        'keep',
      );
      expect(reopened.select('PRAGMA user_version').single['user_version'], 8);
      expect(
        reopened.select('PRAGMA journal_mode').single['journal_mode'],
        'delete',
      );
    },
  );

  test(
    'rejects a populated unversioned database without claiming it',
    () async {
      final fixture = sqlite3.open(path);
      fixture.execute('CREATE TABLE files (value TEXT)');
      fixture.close();
      await expectLater(
        DatabaseService.open(databasePath: path),
        throwsA(_error(DatabaseError.unrecognizedSchema)),
      );

      final reopened = sqlite3.open(path);
      addTearDown(reopened.close);
      expect(reopened.select('PRAGMA user_version').single['user_version'], 0);
      expect(
        reopened
            .select("SELECT name FROM sqlite_schema WHERE type = 'table'")
            .single['name'],
        'files',
      );
    },
  );

  test(
    'drains accepted work, rejects new work and closes idempotently',
    () async {
      await openDatabase();
      final root = await createRoot();
      final pending = files.insert(root.id, _file());
      final closing = database.close();
      expect(database.close(), same(closing));
      await expectLater(files.count(), throwsA(_error(DatabaseError.closed)));
      expect((await pending).rootId, root.id);
      await closing;
      await database.close();
    },
  );

  test(
    'fails all outstanding requests after an unexpected worker error',
    () async {
      await openDatabase();
      // An open transaction escaping a command violates the worker's invariant.
      final request = database.execute('BEGIN IMMEDIATE');
      final queued = files.count();
      await Future.wait([
        expectLater(request, throwsA(_error(DatabaseError.workerUnavailable))),
        expectLater(queued, throwsA(_error(DatabaseError.workerUnavailable))),
      ]).timeout(const Duration(seconds: 5));
      await expectLater(
        files.count(),
        throwsA(_error(DatabaseError.workerUnavailable)),
      );
      await openDatabase();
      expect(await files.count(), 0);
    },
  );

  test(
    'serializes concurrent requests and bounds the worker backlog',
    () async {
      await openDatabase();
      final root = await createRoot();
      final writes = Future.wait([
        for (var i = 0; i < 64; i++)
          files.upsert(root.id, _file(name: 'fixture-$i.txt')),
      ]);
      await expectLater(files.count(), throwsA(_error(DatabaseError.busy)));
      final results = await writes;
      expect(results.map((file) => file.id).toSet(), hasLength(1));
      expect(
        (await files.getById(results.first.id))!.metadata.name,
        'fixture-63.txt',
      );
      expect(await files.count(rootId: root.id), 1);
    },
  );

  test(
    'reports runtime SQLite and probes FTS5 without persisting tables',
    () async {
      await openDatabase();
      final info = database.capabilities;
      expect(info.sqliteVersion, matches(r'^\d+\.\d+\.\d+'));
      expect(
        info.fts5Available,
        isTrue,
        reason: 'The bundled engine enables FTS5',
      );
      expect(
        await database.select(
          "SELECT name FROM temp.sqlite_schema WHERE name LIKE 'seekspan_fts5_probe%'",
        ),
        isEmpty,
      );
      expect(
        await database.select(
          "SELECT name FROM main.sqlite_schema WHERE name LIKE 'seekspan_fts5_probe%'",
        ),
        isEmpty,
      );
    },
  );
}
