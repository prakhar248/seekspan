import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/features/ocr/data/tesseract.dart';
import 'package:seekspan/features/ocr/domain/recognizer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const path = String.fromEnvironment('OCR_LIBRARY');
  test('real bundled Tesseract reads all five synthetic formats and disposes twice', () async {
    for (var pass = 0; pass < 2; pass++) {
      final api = Tesseract(libraryPath: File(path).absolute.path);
      try {
        await api.initialize();
        for (final ext in ['png', 'jpg', 'bmp', 'webp', 'tif']) {
          final bytes = await File('test/fixtures/ocr/schedule.$ext')
              .readAsBytes();
          final result = await api.recognize(bytes, ext);
          expect(result.text, contains('Operating Systems'), reason: ext);
          expect(result.confidence, inInclusiveRange(1, 100));
        }
        final rotated = await File('test/fixtures/ocr/oriented.jpg')
            .readAsBytes();
        expect(
          (await api.recognize(rotated, 'jpg')).text,
          contains('Operating Systems'),
        );
        final blank = await File('test/fixtures/ocr/blank.png').readAsBytes();
        expect((await api.recognize(blank, 'png')).text.trim(), isEmpty);
        await expectLater(
          api.recognize(Uint8List.fromList([66, 77, 0, 0]), 'bmp'),
          throwsA(OcrFailure.invalid),
        );
        await expectLater(
          api.recognize(Uint8List(0), 'heif'),
          throwsA(OcrFailure.unsupported),
        );
      } finally {
        await api.close();
        await api.close();
      }
      await expectLater(api.initialize(), throwsA(OcrFailure.engine));
    }
  }, skip: path.isEmpty ? 'Set OCR_LIBRARY to the built host library' : false);
}
