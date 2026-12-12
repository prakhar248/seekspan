// Run with flutter test tool/benchmark_search_test.dart -r expanded.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/database/database_exception.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/features/search/data/local_search_repository.dart';

// ignore: avoid_print
void report(String line) => print(line);

String storage(String path) => [
  for (final suffix in ['', '-wal', '-shm'])
    File('$path$suffix').existsSync() ? File('$path$suffix').lengthSync() : 0,
].join('/');

void main() {
  for (final count in [1000, 10000, 100000]) {
    test('published search $count', () async {
      final temp = await Directory.systemTemp.createTemp('seekspan-query-');
      addTearDown(() => temp.delete(recursive: true));
      for (final indexed in [false, true]) {
        final path = '${temp.path}/$indexed.db';
        final opening = Stopwatch()..start();
        var db = await DatabaseService.open(databasePath: path);
        addTearDown(db.close);
        report(
          'OPEN_US $count $indexed ${opening.elapsedMicroseconds} sqlite=${db.capabilities.sqliteVersion} mode=${db.capabilities.journalMode}',
        );
        if (!indexed) await db.execute('DROP INDEX files_by_search_name');
        await db.execute(
          "INSERT INTO indexed_roots(id,display_name,locator,platform,created_at,status) VALUES('r','fixture','x','windows',0,'pending')",
        );
        String name(int i) =>
            '${i % 17 == 0 ? '雪' : 'report'}-${i.toString().padLeft(6, '0')}.${i.isEven ? 'txt' : 'csv'}';
        for (final run in ['initial', 'refresh']) {
          final runTimer = Stopwatch()..start();
          await db.execute(
            "INSERT INTO index_runs(id,root_id,status) VALUES(?,'r','running')",
            [run],
          );
          for (var i = 0; i < count; i += 500) {
            await db.executeBatch(
              'INSERT INTO staged_files(run_id,locator,name,extension,size_bytes) VALUES(?,?,?,?,?)',
              [
                for (var j = i; j < i + 500 && j < count; j++)
                  [
                    run,
                    'f$j',
                    name(j),
                    j.isEven ? 'txt' : 'csv',
                    run == 'refresh' && j == 0 ? 2 : 1,
                  ],
              ],
            );
          }
          final timer = Stopwatch()..start();
          final publish = db.publishIndex(run, count);
          final queued = LocalSearchRepository(db).search('000000');
          final stats = await publish;
          final page = await queued;
          final queuedUs = timer.elapsedMicroseconds;
          final totalUs = runTimer.elapsedMicroseconds;
          expect(page.results.single.name, name(0));
          report(
            'PUB $count $indexed $run ${stats['publication_us']} queued_us=$queuedUs end_to_end_us=$totalUs db/wal/shm=${storage(path)}',
          );
        }
        await db.close();
        report('CLOSED $count $indexed ${storage(path)}');
        if (!indexed) continue;
        final cold = Stopwatch()..start();
        db = await DatabaseService.open(databasePath: path);
        addTearDown(db.close);
        final search = LocalSearchRepository(db);
        await search.search(name(count - 1));
        report('REOPEN_PLUS_FIRST_US $count ${cold.elapsedMicroseconds}');
        // Disposable prototype. Its rowids are valid for this read-only fixture
        // interval. Production has no FTS mapping or write triggers.
        var trigram = false;
        if (db.capabilities.fts5Available) {
          try {
            await db.execute(
              "CREATE VIRTUAL TABLE temp.grams USING fts5(folded,content='',tokenize='trigram case_sensitive 1')",
            );
            trigram = true;
          } on DatabaseException catch (error) {
            if (error.sqliteCode != 1) rethrow;
            report('TRIGRAM prototype unavailable');
          }
        }
        if (trigram) {
          final build = Stopwatch()..start();
          await db.execute(
            'INSERT INTO grams(rowid,folded) SELECT rowid,folded FROM files',
          );
          report('TRIGRAM_BUILD_US $count ${build.elapsedMicroseconds}');
        }
        for (final (label, term, ext) in [
          ('exact', name(count - 1), null),
          (
            'prefix',
            'report-${(count - 1).toString().padLeft(6, '0').substring(0, 4)}',
            null,
          ),
          ('common', 'port', null),
          ('rare', (count - 1).toString().padLeft(6, '0'), null),
          ('one', 'r', null),
          ('two', 'po', null),
          ('ext', 'port', 'csv'),
          ('miss', 'no-such-name', null),
          ('unicode', '雪-0', null),
        ]) {
          final expected = (await search.search(
            term,
            extension: ext,
          )).results.map((r) => r.fileId).toList();
          for (final backend in [
            'btree',
            'scan',
            if (trigram && term.runes.length >= 3) 'trigram',
          ]) {
            final samples = <int>[];
            for (var k = -1; k < 32; k++) {
              final timer = Stopwatch()..start();
              final List<String> ids;
              if (backend == 'btree') {
                ids = (await search.search(
                  term,
                  extension: ext,
                )).results.map((r) => r.fileId).toList();
              } else {
                final rows = await db.select(
                  '''
                  SELECT f.id,f.name,f.root_id,f.extension,f.size_bytes,f.modified_at,r.status FROM files f NOT INDEXED
                  JOIN indexed_roots r ON r.id=f.root_id
                  WHERE instr(f.folded,?1)>0
                  ${ext == null ? '' : 'AND f.extension=?2'}
                  ${backend == 'trigram' ? 'AND f.rowid IN (SELECT rowid FROM grams WHERE grams MATCH ?${ext == null ? 2 : 3})' : ''}
                  ORDER BY CASE WHEN f.folded=?1 THEN 0 WHEN instr(f.folded,?1)=1 THEN 1 ELSE 2 END,f.folded,f.id LIMIT 51
                ''',
                  [
                    term,
                    ?ext,
                    if (backend == 'trigram') '"${term.replaceAll('"', '""')}"',
                  ],
                );
                ids = rows.take(50).map((r) => r['id'] as String).toList();
              }
              if (k >= 0) samples.add(timer.elapsedMicroseconds);
              expect(ids, expected);
            }
            samples.sort();
            report(
              'QUERY $count $label $backend ${expected.length} ${(samples[15] + samples[16]) / 2} ${samples[30]} ${samples.last}',
            );
          }
        }
        for (final predicate in [
          'folded >= ? AND folded < ?',
          'instr(folded,?) > 1',
        ]) {
          final plan = await db.select(
            'EXPLAIN QUERY PLAN SELECT folded,id FROM files WHERE $predicate ORDER BY folded,id LIMIT 51',
            predicate.startsWith('folded') ? ['report', 'reporu'] : ['port'],
          );
          report('PLAN $count ${plan.map((r) => r['detail']).join(' ')}');
        }
        await db.close();
      }
    }, timeout: const Timeout(Duration(minutes: 15)));
  }
}
