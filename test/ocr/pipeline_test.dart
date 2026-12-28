import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/core/database/database_schema.dart';
import 'package:seekspan/core/database/database_exception.dart';
import 'package:seekspan/features/ocr/application/ocr_controller.dart';
import 'package:seekspan/features/ocr/data/ocr_repository.dart';
import 'package:seekspan/features/ocr/data/image_decoder.dart';
import 'package:seekspan/features/ocr/domain/recognizer.dart';
import 'package:seekspan/features/search/data/local_search_repository.dart';
import 'package:seekspan/features/search/domain/search_page.dart';
import 'package:sqlite3/sqlite3.dart';

const found = (text: 'Operating\nSystems Exam Schedule', confidence: 92);

class _Fake implements Recognizer {
  int calls = 0, closed = 0, active = 0, peak = 0;
  Completer<void>? hold;
  final entered = Completer<void>();
  @override
  Future<void> initialize() async {}
  @override
  Future<void> close() async {
    closed++;
  }

  @override
  Future<Recognition> recognize(Uint8List b, String ext) async {
    calls++;
    if (++active > peak) peak = active;
    if (!entered.isCompleted) entered.complete();
    await hold?.future;
    active--;
    if (b.first == 0) throw OcrFailure.invalid;
    if (b.first == 1) return (text: '', confidence: 0);
    return found;
  }
}

void main() {
  late DatabaseService db;
  late OcrRepository store;
  late LocalSearchRepository search;
  late String path;
  Future<void> open() async {
    db = await DatabaseService.open(databasePath: path);
    store = OcrRepository(db);
    search = LocalSearchRepository(db);
  }

  Future<void> add(String name, {String root = 'r'}) async {
    await db.execute(
      """INSERT INTO files(root_id,name,extension,locator,indexed_at,modified_at,size_bytes)
      VALUES(?,?,?,?,1,2,100)""",
      [root, name, name.split('.').last, name],
    );
  }

  Future<void> drain() async {
    while (true) {
      final job = await store.claim();
      if (job == null) break;
      expect(await store.finish(job, result: found), isTrue);
    }
  }

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('seekspan-ocr-');
    path = '${dir.path}/index.db';
    addTearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });
    await open();
    for (final id in ['r', 's']) {
      await db.execute(
        """INSERT INTO indexed_roots(id,display_name,locator,platform,created_at,status,last_indexed_at)
       VALUES(?,?,?,'windows',1,'indexed',1)""",
        [id, id, id],
      );
    }
  });

  test('explicit enrollment, lower OCR tier, filters, literal FTS, deduplication and keysets', () async {
    for (final name in [
      'a.png',
      'b.jpg',
      'Operating.png',
      'my operating.txt',
      'ignored.heic',
    ]) {
      await add(name);
    }
    await add('x.png', root: 's');
    expect((await store.status()).enabled, isFalse);
    await store.enable(true);
    expect(await store.claim(), isNull);
    await store.enroll('r');
    await drain();
    expect((await store.status()).counts, {'ready': 3});
    final page = await search.search('operating', limit: 2);
    expect(page.results.map((e) => e.name), [
      'Operating.png',
      'my operating.txt',
    ]);
    final next = await search.search('operating', limit: 1, after: page.next);
    expect(next.results.single.match, FilenameMatch.imageText);
    expect(next.results.single.name, 'a.png');
    final last = await search.search('operating', limit: 1, after: next.next);
    expect(last.results.single.name, 'b.jpg');
    expect(last.next, isNull);
    expect(
      (await search.search(
        'Operating Systems',
        extension: '.JPG',
        rootId: 'r',
      )).results.single.snippet,
      'Operating Systems Exam Schedule',
    );
    expect((await search.search('Exam', rootId: 's')).results, isEmpty);
    expect((await search.search('ex')).results, isEmpty);
    expect((await search.search('xyz" OR "exam')).results, isEmpty);
    await store.enable(false);
    await db.close();
    await open();
    expect((await store.status()).enabled, isFalse);
    expect((await store.status()).roots, {'r'});
    expect((await search.search('exam')).results, hasLength(3));
    await store.remove('r');
    expect((await search.search('exam')).results, isEmpty);
    expect((await search.search('Operating.png')).results, hasLength(1));
  });

  test('unchanged publication, changed evidence, stale completion, deletion and cascade', () async {
    await store.enroll('r');
    await store.enable(true);
    await add('a.png');
    await drain();
    await db.execute('UPDATE files SET indexed_at=3');
    expect(await store.claim(), isNull);
    await db.execute("UPDATE files SET object_evidence='new'");
    expect((await search.search('exam')).results, isEmpty);
    final old = (await store.claim())!;
    await db.execute('UPDATE files SET modified_at=4');
    expect(await store.finish(old, result: found), isFalse);
    await drain();
    await db.execute('DELETE FROM files');
    expect((await search.search('exam')).results, isEmpty);
    await add('b.jpg');
    await drain();
    await db.execute("DELETE FROM indexed_roots WHERE id='r'");
    expect((await store.status()).counts, isEmpty);
    expect((await search.search('exam')).results, isEmpty);
    await db.execute(
      "INSERT INTO ocr_fts(ocr_fts,rank) VALUES('integrity-check',1)",
    );
    expect(await db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('restart resumes unfinished work, quarantines repeated crashes and supports retry', () async {
    await store.enroll('r');
    await store.enable(true);
    await add('a.jpg');
    for (var i = 1; i <= 3; i++) {
      expect((await store.claim())!.attempt, i);
      await db.close();
      await open();
    }
    expect(await store.claim(), isNull);
    expect((await store.status()).counts, {'interrupted': 1});
    await store.rebuild(failuresOnly: true);
    await drain();
    expect((await store.status()).counts, {'ready': 1});
    await store.rebuild(failuresOnly: false);
    expect((await search.search('exam')).results, isEmpty);
    await drain();
    expect((await search.search('exam')).results, hasLength(1));
  });

  test('access retries back off and cap at three attempts', () async {
    await store.enroll('r');
    await store.enable(true);
    await add('a.jpg');
    for (var i = 0; i < 3; i++) {
      await store.finish((await store.claim())!, error: OcrFailure.unavailable);
      expect(await store.claim(), isNull);
      await db.execute('UPDATE ocr_items SET retry_at=0');
    }
    expect((await store.status()).counts, {'unavailable': 1});
    expect(await store.nextRetry(), isNull);
  });

  test('one in flight, pause discards active result, resume, failure isolation and permission loss', () async {
    await store.enroll('r');
    await store.enable(true);
    for (var i = 0; i < 5; i++) {
      await add('$i.png');
    }
    final api = _Fake()..hold = Completer<void>();
    var authorized = true, invalidations = 0;
    final controller = OcrController(
      store,
      () => api,
      (job, _) async =>
          Uint8List.fromList([int.parse((job.file['name'] as String)[0])]),
      (_) async => authorized,
      changed: () {},
      invalidate: () {
        invalidations++;
      },
    );
    addTearDown(controller.close);
    controller.wake();
    await api.entered.future;
    await controller.enable(false);
    api.hold!.complete();
    await controller.active;
    expect(api.closed, 1);
    expect((await store.status()).counts, {'pending': 5});
    await controller.enable(true);
    await controller.active;
    expect((await store.status()).counts, {
      'invalid': 1,
      'empty': 1,
      'ready': 3,
    });
    controller.wake();
    await controller.active;
    expect(api.calls, 6);
    expect(api.peak, 1);
    authorized = false;
    controller.wake();
    await controller.active;
    expect((await store.status()).roots, isEmpty);
    expect(invalidations, 1);
    expect((await search.search('exam')).results, isEmpty);
  });

  test('v6 migration preserves publication, defaults off and rolls back DDL conflicts', () async {
    await db.close();
    final old = sqlite3.open('$path.v6');
    old.execute(createIndexedRoots);
    old.execute(createFiles);
    old.execute(createFilesRootIdIndex);
    old.execute(createIndexingSchema);
    old.execute(createFilenameSearch);
    old.execute(createPeerTrust);
    old.execute(createSharing);
    old.execute("""ALTER TABLE files ADD COLUMN object_evidence TEXT;
      ALTER TABLE staged_files ADD COLUMN object_evidence TEXT;
      INSERT INTO indexed_roots VALUES('x','fixture','tree','windows',0,1,'indexed',NULL);
      INSERT INTO files(id,root_id,name,extension,locator,indexed_at) VALUES('img','x','a.png','png','opaque',1);
      CREATE TABLE ocr_items(conflict TEXT);
      PRAGMA user_version=6;""");
    old.close();
    path = '$path.v6';
    await expectLater(open(), throwsA(isA<DatabaseException>()));
    final verify = sqlite3.open(path);
    expect(verify.userVersion, 6);
    expect(verify.select('PRAGMA table_info(peer_root_grants)').length, 6);
    verify.execute('DROP TABLE ocr_items');
    verify.close();
    await open();
    expect((await store.status()).roots, isEmpty);
    expect((await search.search('a.png')).results.single.fileId, 'img');
  });

  test('encoded, decoded and TIFF bounds precede allocation', () async {
    expect(
      () => checkHeader(Uint8List(maxEncodedBytes + 1), 'jpg'),
      throwsA(OcrFailure.oversized),
    );
    final data = ByteData.sublistView(
      await File('test/fixtures/ocr/schedule.tif').readAsBytes(),
    );
    final offset = data.getUint32(4, Endian.little);
    expect(data.getUint16(offset + 2, Endian.little), 256);
    data.setUint32(offset + 10, 9000, Endian.little);
    expect(
      () => decodeTiff(data.buffer.asUint8List()),
      throwsA(OcrFailure.oversized),
    );
  });
}
