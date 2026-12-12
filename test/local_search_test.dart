import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/database/database_exception.dart';
import 'package:seekspan/core/database/database_schema.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/features/indexing/data/indexed_file_repository.dart';
import 'package:seekspan/features/indexing/domain/indexed_file.dart';
import 'package:seekspan/features/indexing/domain/indexed_root.dart';
import 'package:seekspan/features/indexing/domain/scanned_file.dart';
import 'package:seekspan/features/search/data/local_search_repository.dart';
import 'package:seekspan/features/search/domain/search_page.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late DatabaseService db;
  late String path;
  late LocalSearchRepository search;
  late IndexedFileRepository files;
  Future<void> open() async {
    db = await DatabaseService.open(databasePath: path);
    addTearDown(db.close);
    search = LocalSearchRepository(db);
    files = IndexedFileRepository(db);
  }

  IndexedFileMetadata meta(String name, [String? loc]) => IndexedFileMetadata(
    name: name,
    extension: scanFileExtension(name),
    locator: loc ?? name,
    indexedAt: DateTime.utc(2026),
  );
  Future<List<String>> names(String q, {String? ext, String? root}) async =>
      (await search.search(
        q,
        extension: ext,
        rootId: root,
      )).results.map((r) => r.name).toList();
  Matcher failure(DatabaseError kind) =>
      isA<DatabaseException>().having((e) => e.kind, 'kind', kind);
  setUp(() async {
    final tmp = await Directory.systemTemp.createTemp('seekspan-search-');
    addTearDown(() => tmp.delete(recursive: true));
    path = '${tmp.path}/search.db';
    await open();
    await db.executeBatch(
      "INSERT INTO indexed_roots(id,display_name,locator,platform,status,created_at) VALUES(?,'fixture',?,'windows','indexed',0)",
      [
        ['a', 'a'],
        ['b', 'b'],
      ],
    );
  });
  test(
    'literal scalar sequences, case, punctuation and all query lengths',
    () async {
      const fixtures = [
        'A',
        'AB',
        'abc',
        'École.txt',
        'école.txt',
        'e\u0301cole',
        'ß',
        'SS',
        'x🚀a🎵',
        'a  b.txt',
        'a b.txt',
        "it's 100%_safe",
        '"OR" NEAR(*)',
        'brackets[?]',
        'foo.bar.gz',
        '.hidden',
        'trailing.',
        'x\u{10ffff}',
        '\u{10ffff}tail',
        '\ud7fftail',
      ];
      await files.upsertBatch('a', fixtures.map((s) => meta(s)).toList());
      for (final indexed in [true, false]) {
        if (!indexed) await db.execute('DROP INDEX files_by_search_name');
        for (final term in [
          ' a ',
          'AB',
          'ABC',
          'é',
          'É',
          'cole',
          'e\u0301',
          'SS',
          '🚀',
          '🚀a',
          '🚀a🎵',
          'a  b',
          '100%_',
          "'s",
          '"OR"',
          'NEAR(*)',
          '[?]',
          'foo.bar',
          '\u{10ffff}',
          '\ud7ff',
          '_',
          '%',
          'absent',
        ]) {
          String fold(String s) =>
              s.replaceAllMapped(RegExp('[A-Z]'), (m) => m[0]!.toLowerCase());
          final expected = fixtures.where(
            (s) => fold(s).contains(fold(term.trim())),
          );
          expect(await names(term), unorderedEquals(expected), reason: term);
        }
      }
      expect(await names('foo', ext: ' .GZ '), ['foo.bar.gz']);
      expect(await names('hidden', ext: ''), ['.hidden']);
      expect(await names('trailing', ext: ''), ['trailing.']);
      expect(await names('foo', ext: ''), isEmpty);
      expect(await names('', ext: 'txt'), isEmpty);
      expect(await names(' \t\n'), isEmpty);
      for (final invalid in [' ' * 513, '\u0000', '\ud800']) {
        await expectLater(
          search.search(invalid),
          throwsA(failure(DatabaseError.invalidInput)),
        );
      }
    },
  );
  test('rank and keyset cross all bands, names, roots and duplicate IDs distinctly', () async {
    for (final root in ['a', 'b']) {
      await files.upsertBatch(
        root,
        [
          'Ann',
          'Annex',
          'anNual',
          'Joann',
          'xann',
        ].map((s) => meta(s)).toList(),
      );
    }
    await db.execute(
      "UPDATE indexed_roots SET status='inaccessible' WHERE id='b'",
    );
    final all = (await search.search('ANN')).results;
    expect(all.map((r) => r.match), [
      ...List.filled(2, FilenameMatch.exact),
      ...List.filled(4, FilenameMatch.prefix),
      ...List.filled(4, FilenameMatch.substring),
    ]);
    expect(all.map((r) => r.name), [
      'Ann',
      'Ann',
      'Annex',
      'Annex',
      'anNual',
      'anNual',
      'Joann',
      'Joann',
      'xann',
      'xann',
    ]);
    expect(
      all
          .where((r) => r.rootId == 'b')
          .every(
            (r) =>
                r.rootStatus == IndexedRootStatus.inaccessible &&
                r.modifiedAt == null,
          ),
      isTrue,
    );
    expect(await names('ann', root: 'a'), hasLength(5));
    final ids = <String>[];
    SearchCursor? cursor;
    do {
      final page = await search.search(
        'ann',
        after: cursor,
        limit: 1,
        requestId: 42,
      );
      expect(page.requestId, 42);
      ids.add(page.results.single.fileId);
      cursor = page.next;
    } while (cursor != null);
    expect(ids, all.map((r) => r.fileId));
    expect(ids.toSet(), hasLength(10));
    final next = (await search.search('ann', limit: 1)).next;
    await expectLater(
      search.search('ann', rootId: 'a', after: next),
      throwsA(failure(DatabaseError.invalidInput)),
    );
    for (final limit in [0, 201]) {
      await expectLater(
        search.search('ann', limit: limit),
        throwsA(failure(DatabaseError.invalidInput)),
      );
    }
  });
  test('batch, direct writes, cascades and scan-only execution agree', () async {
    final file = await files.insert('a', meta('aBc.txt'));
    expect(await names('abc'), ['aBc.txt']);
    await files.update(file.id, meta('Other.txt'));
    expect(await names('abc'), isEmpty);
    await files.upsert('a', meta('New.txt', 'Other.txt'));
    final batch = [for (var i = 0; i < 205; i++) meta('a$i.txt')];
    await files.upsertBatch('b', batch);
    expect((await search.search('txt')).results, hasLength(50));
    expect((await search.search('txt', limit: 200)).results, hasLength(200));
    final before = await names('txt');
    await db.execute('DROP INDEX files_by_search_name');
    expect(await names('txt'), before);
    await db.execute(
      'CREATE INDEX files_by_search_name ON files(folded,id,root_id,extension)',
    );
    expect(await files.delete(file.id), isTrue);
    expect(await names('new'), isEmpty);
    await db.execute("DELETE FROM indexed_roots WHERE id='b'");
    expect(await names('txt'), isEmpty);
  });
  test(
    'staging, rollback after reconciliation, cancellation and restart',
    () async {
      await files.insert('a', meta('prior.txt'));
      Future<void> stage(String run) async {
        await db.execute(
          "INSERT INTO index_runs(id,root_id,status) VALUES(?,'a','running')",
          [run],
        );
        await db.execute(
          "INSERT INTO staged_files(run_id,locator,name,extension) VALUES(?,'new','new.txt','txt')",
          [run],
        );
      }

      for (final status in ['incomplete', 'cancelled']) {
        await stage(status);
        expect(await names('txt'), ['prior.txt']);
        await db.execute('UPDATE index_runs SET status=? WHERE id=?', [
          status,
          status,
        ]);
        expect(await names('txt'), ['prior.txt']);
      }
      await stage('publish');
      await db.execute(
        "CREATE TRIGGER fault BEFORE UPDATE OF status ON index_runs WHEN NEW.status='success' BEGIN SELECT RAISE(ABORT,'fixture'); END",
      );
      await expectLater(
        db.publishIndex('publish', 1),
        throwsA(failure(DatabaseError.constraintViolation)),
      );
      expect(await names('txt'), ['prior.txt']);
      await db.execute('DROP TRIGGER fault');
      await db.publishIndex('publish', 1);
      expect(await names('txt'), ['new.txt']);
      await db.close();
      await open();
      expect(await names('txt'), ['new.txt']);
    },
  );
  test(
    'v2 migration indexes published names and keeps IDs and run history',
    () async {
      await db.close();
      path = '$path-v2';
      final legacy = sqlite3.open(path);
      legacy.execute(createIndexedRoots);
      legacy.execute(createFiles);
      legacy.execute(createFilesRootIdIndex);
      legacy.execute(createIndexingSchema);
      legacy.execute(
        "INSERT INTO indexed_roots(id,display_name,locator,platform,status,created_at) VALUES('r','fixture','x','android','indexed',1)",
      );
      legacy.execute(
        "INSERT INTO files(id,root_id,name,extension,locator,indexed_at) VALUES('f','r','Preserved.txt','txt','x',1)",
      );
      legacy.execute(
        "INSERT INTO index_runs(id,root_id,status) VALUES('old','r','success'),('partial','r','running')",
      );
      legacy.execute(
        "INSERT INTO staged_files(run_id,locator,name,extension) VALUES('partial','y','Secret.txt','txt')",
      );
      legacy.execute('PRAGMA user_version=2');
      legacy.close();
      await open();
      expect((await search.search('txt')).results.single.fileId, 'f');
      expect(
        (await db.select('SELECT status FROM index_runs ORDER BY id'))
            .map((r) => r['status']),
        ['success', 'interrupted'],
      );
      expect(
        (await db.select('PRAGMA integrity_check')).single.values.single,
        'ok',
      );
    },
  );
  test(
    'backlog, concurrent identity, unexpected exit and closed errors',
    () async {
      final group = Future.wait([
        for (var i = 0; i < 64; i++) search.search('fixture', requestId: i),
      ]);
      await expectLater(
        search.search('more'),
        throwsA(failure(DatabaseError.busy)),
      );
      expect(
        (await group).map((p) => p.requestId),
        List.generate(64, (i) => i),
      );
      await Future.wait([
        expectLater(
          db.execute('BEGIN'),
          throwsA(failure(DatabaseError.workerUnavailable)),
        ),
        expectLater(
          search.search('fixture'),
          throwsA(failure(DatabaseError.workerUnavailable)),
        ),
      ]);
      await open();
      await db.close();
      await expectLater(
        search.search('closed'),
        throwsA(failure(DatabaseError.closed)),
      );
    },
  );
}
