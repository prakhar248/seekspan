// Run only under a disposable application ID (docs/TESTING.md).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/core/filename.dart';
import 'package:seekspan/features/ocr/data/ocr_repository.dart';
import 'package:seekspan/features/ocr/data/tesseract.dart';
import 'package:seekspan/features/search/data/local_search_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: Text('Seekspan · Synthetic OCR check')),
    ),
  );
  final api = Tesseract();
  DatabaseService? db;
  String stage = 'fixture';
  try {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawColor(const Color(0xffffffff), BlendMode.src);
    final text = TextPainter(
      text: const TextSpan(
        text: 'Operating Systems Exam Schedule\nMonday December 21',
        style: TextStyle(color: Color(0xff000000), fontSize: 52),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    text.paint(canvas, const Offset(36, 28));
    text.dispose();
    final picture = recorder.endRecording();
    final image = await picture.toImage(1024, 230);
    picture.dispose();
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    stage = 'init';
    final timer = Stopwatch()..start();
    await api.initialize();
    final init = timer.elapsedMilliseconds;
    stage = 'recognition';
    timer.reset();
    final result = await api.recognize(png!.buffer.asUint8List(), 'png');
    final elapsed = timer.elapsedMilliseconds;
    if (!result.text.contains('Operating Systems')) throw StateError(stage);
    stage = 'sqlite';
    final dir = await Directory((await getApplicationSupportDirectory()).path)
        .createTemp('ocr-');
    db = await DatabaseService.open(
      databasePath: dir.uri.resolve('smoke.db').toFilePath(),
    );
    await db.execute("""INSERT INTO indexed_roots(id,display_name,locator,platform,created_at,status,last_indexed_at)
        VALUES('r','demo','synthetic','android',1,'indexed',1)""");
    await db.execute(
      """INSERT INTO files(root_id,name,extension,locator,indexed_at)
        VALUES('r','img.png','png','synthetic',2)""",
    );
    final store = OcrRepository(db);
    await store.enable(true);
    await store.enroll('r');
    await store.finish((await store.claim())!, result: result);
    stage = 'search';
    final rows = await LocalSearchRepository(db).search('Operating Systems');
    if (rows.results.single.match != FilenameMatch.imageText) {
      throw StateError(stage);
    }
    await db.close();
    await dir.delete(recursive: true);
    await api.close();
    debugPrint(
      'SeekspanOcr PASS initMs=$init recognizeMs=$elapsed rss=${ProcessInfo.currentRss}',
    );
  } catch (_) {
    debugPrint('SeekspanOcr FAIL $stage');
  } finally {
    await db?.close();
    await api.close();
  }
}
