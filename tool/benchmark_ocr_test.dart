// Real NTFS opens, codecs, Tesseract and the shared database. No private files.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/features/indexing/application/indexing_coordinator.dart';
import 'package:seekspan/features/indexing/application/indexing_session.dart';
import 'package:seekspan/features/indexing/data/windows/windows_file_scanner.dart';
import 'package:seekspan/features/indexing/domain/indexed_root.dart';
import 'package:seekspan/features/ocr/data/image_source.dart';
import 'package:seekspan/features/ocr/data/ocr_repository.dart';
import 'package:seekspan/features/ocr/data/tesseract.dart';
import 'package:seekspan/features/search/data/local_search_repository.dart';
import 'package:seekspan/features/transfers/data/transfer_storage.dart';

// Windows benchmark only. Load a system font because the host test font
// replaces letters with rectangles. Never bundle the system font.
Future<void> _pages(Directory tree) async {
  final font = File('${Platform.environment['WINDIR']}/Fonts/arial.ttf');
  final loader = FontLoader('Benchmark')
    ..addFont(font.readAsBytes().then(ByteData.sublistView));
  await loader.load();
  const sizes = [(1080, 1920), (1920, 1080), (1600, 2200), (3000, 4000)];
  for (final (w, h) in sizes) {
    for (final dense in [false, true]) {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawColor(
        ui.Color(dense ? 0xffffffff : 0xffeef4fb),
        ui.BlendMode.src,
      );
      final left = w * .08;
      final heading = min(w, h) / 19;
      void line(String text, double y, double size) {
        final paragraph =
            (ui.ParagraphBuilder(
                    ui.ParagraphStyle(fontFamily: 'Benchmark', fontSize: size),
                  )
                  ..pushStyle(ui.TextStyle(color: const ui.Color(0xff193048)))
                  ..addText(text))
                .build();
        paragraph.layout(ui.ParagraphConstraints(width: w - 2 * left));
        canvas.drawParagraph(paragraph, ui.Offset(left, y));
        paragraph.dispose();
      }

      line('Operating Systems', h * .08, heading);
      line('Final exam timetable', h * .08 + heading * 1.5, heading * .7);
      final rows = dense ? 14 : 3;
      for (var n = 0; n < rows; n++) {
        line(
          'Room ${n + 100}     December ${n + 1}     Group ${n + 1}',
          h * (.30 + n * .60 / rows),
          heading * (dense ? .45 : .62),
        );
      }
      final picture = recorder.endRecording();
      final image = await picture.toImage(w, h);
      picture.dispose();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await File('${tree.path}/page-$w-$dense.png')
          .writeAsBytes(Uint8List.sublistView(data!));
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'synthetic image search and incremental refresh',
    () async {
      const library = String.fromEnvironment(
        'OCR_LIBRARY',
        defaultValue: 'build/windows/x64/runner/Release/seekspan_ocr.dll',
      );
      final api = Tesseract(libraryPath: File(library).absolute.path);
      final temp = await Directory.systemTemp.createTemp('seekspan-ocr-');
      addTearDown(() => temp.delete(recursive: true));
      final tree = Directory('${temp.path}/images')..createSync();
      final private = Directory('${temp.path}/private')..createSync();
      const formats = ['jpg', 'png', 'bmp', 'tif', 'webp'];
      for (var i = 0; i < 4; i++) {
        for (final ext in formats) {
          await File('test/fixtures/ocr/schedule.$ext')
              .copy('${tree.path}/$i.$ext');
        }
      }
      await _pages(tree);
      for (final name in ['blank.png', 'oriented.jpg']) {
        await File('test/fixtures/ocr/$name').copy('${tree.path}/$name');
      }
      final db = await DatabaseService.open(
        databasePath: '${private.path}/index.db',
      );
      addTearDown(db.close);
      final scanner = WindowsFileScanner.forSyntheticFixture(
        fixturePrivatePath: private.path,
      );
      final engine = IndexingCoordinator.forFixture(
        db,
        IndexedPlatform.windows,
        scanner,
        (p, _) => scanner.canOpenRoot(p),
      );
      addTearDown(engine.dispose);
      final root = await engine.registerWindows(tree.path, 'Synthetic');
      final ocr = OcrRepository(db);
      await ocr.enable(true);
      await ocr.enroll(root.id);
      Future<void> refresh() async {
        expect(
          (await engine.refresh(root.id).result).outcome,
          IndexOutcome.success,
        );
      }

      await refresh();
      final read = verifiedImages(() => WindowsStorage([private.path]));
      final before = ProcessInfo.currentRss;
      var peak = before;
      final sample = Timer.periodic(
        const Duration(milliseconds: 20),
        (_) => peak = max(peak, ProcessInfo.currentRss),
      );
      addTearDown(sample.cancel);
      final timer = Stopwatch()..start();
      addTearDown(api.close);
      await api.initialize();
      final init = timer.elapsedMicroseconds;
      final overall = Stopwatch()..start();
      final latencies = <int>[];
      while (true) {
        final job = await ocr.claim();
        if (job == null) break;
        final bytes = await read(job, () => false);
        timer.reset();
        final result = await api.recognize(
          bytes,
          job.file['extension'] as String,
        );
        latencies.add(timer.elapsedMicroseconds);
        if (job.file['name'] == 'blank.png') {
          expect(result.text.trim(), isEmpty);
        } else {
          expect(
            result.text,
            contains('Operating Systems'),
            reason: job.file['name'] as String,
          );
        }
        expect(await ocr.finish(job, result: result), isTrue);
      }
      overall.stop();
      expect(latencies, hasLength(30));
      latencies.sort();
      sample.cancel();
      await api.close();
      final search = LocalSearchRepository(db);
      final queries = <int>[];
      for (var i = 0; i < 50; i++) {
        timer.reset();
        final hits = await search.search('Operating Systems');
        queries.add(timer.elapsedMicroseconds);
        expect(hits.results, hasLength(29));
      }
      queries.sort();
      timer.reset();
      await refresh();
      final repeat = timer.elapsedMicroseconds;
      expect(await ocr.claim(), isNull);
      await File('${tree.path}/0.png').writeAsBytes([0, 1]);
      await File('${tree.path}/0.jpg').delete();
      await refresh();
      expect((await search.search('Operating Systems')).results, hasLength(27));
      expect((await ocr.claim())!.file['name'], '0.png');
      expect(await ocr.claim(), isNull);
      // ignore: avoid_print
      print(
        'OCR initUs=$init images=30 readRecognizeCommitUs=${overall.elapsedMicroseconds} '
        'decodeAndRecognizeP50Us=${latencies[14]} p95Us=${latencies[28]} '
        'rssBefore=$before sampledPeak=$peak searchP50Us=${queries[24]} '
        'searchP95Us=${queries[47]} unchangedRefreshUs=$repeat',
      );
    },
    skip: !Platform.isWindows,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
