import 'dart:typed_data';

enum OcrFailure implements Exception {
  invalid,
  unsupported,
  oversized,
  unavailable,
  recognition,
  engine,
  cancelled,
}

typedef Recognition = ({String text, int confidence});

abstract interface class Recognizer {
  Future<void> initialize();
  Future<Recognition> recognize(Uint8List bytes, String extension);
  Future<void> close();
}

const maxEncodedBytes = 12 * 1024 * 1024;
const modelVersion = 'tessdata_fast:87416418657359cb625c412a48b6e1d6d41c29bd';
const engineVersion = '5.5.6';
const language = 'eng';
