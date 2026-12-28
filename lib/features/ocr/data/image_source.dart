import 'dart:math';
import 'dart:typed_data';

import '../../transfers/data/transfer_storage.dart';
import '../domain/recognizer.dart';
import 'ocr_repository.dart';

typedef ImageSource = Future<Uint8List> Function(
  OcrJob job,
  bool Function() cancelled,
);

/// Use the same guarded handle/descriptor from open through EOF checks.
/// No locator is ever opened via File or handed to Tesseract.
ImageSource verifiedImages(TransferStorage Function() create) =>
    (job, cancelled) async {
      final size = job.file['size_bytes'] as int?;
      if (size == null || job.file['modified_at'] == null) {
        throw OcrFailure.unsupported;
      }
      if (size == 0) throw OcrFailure.invalid;
      if (size > maxEncodedBytes) throw OcrFailure.oversized;
      final source = create();
      try {
        await source.open(job.file);
        final bytes = Uint8List(size);
        var offset = 0;
        while (offset < size) {
          if (cancelled()) throw OcrFailure.cancelled;
          if (source is AndroidStorage) await source.checkRead();
          final n = min(65536, size - offset);
          final chunk = await source.read(n);
          if (chunk.length != n) throw OcrFailure.unavailable;
          bytes.setRange(offset, offset + n, chunk);
          offset += n;
        }
        // Validate length, metadata and the original object at EOF.
        await source.digest();
        return bytes;
      } finally {
        await source.close();
      }
    };
