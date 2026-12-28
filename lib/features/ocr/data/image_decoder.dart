import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../domain/recognizer.dart';

typedef Raster = ({Uint8List bytes, int width, int height});

void _checkSize(int w, int h) {
  if (w < 1 || h < 1) throw OcrFailure.invalid;
  if (w > 8192 || h > 8192 || w * h > 13000000) throw OcrFailure.oversized;
}

bool isTiff(String suffix) => suffix == 'tif' || suffix == 'tiff';

/// Do not allow platform fallback to arbitrary other file formats.
void checkHeader(Uint8List bytes, String suffix) {
  if (bytes.length > maxEncodedBytes) throw OcrFailure.oversized;
  bool starts(List<int> magic, [int at = 0]) {
    if (bytes.length < at + magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[at + i] != magic[i]) return false;
    }
    return true;
  }

  final valid = switch (suffix) {
    'jpg' || 'jpeg' => starts([255, 216, 255]),
    'png' => starts([137, 80, 78, 71, 13, 10, 26, 10]),
    'webp' => starts('RIFF'.codeUnits) && starts('WEBP'.codeUnits, 8),
    'bmp' => starts([66, 77]),
    'tif' || 'tiff' => starts([73, 73, 42, 0]) || starts([77, 77, 0, 42]),
    _ => throw OcrFailure.unsupported,
  };
  if (!valid) throw OcrFailure.invalid;
}

/// Header inspection precedes pixel allocation. Flutter dispatches codec work
/// asynchronously and applies encoded orientation where supported by SkCodec.
Future<Raster> decodeRaster(Uint8List bytes) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? frame;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final w = descriptor.width, h = descriptor.height;
    _checkSize(w, h);
    final scale = min(1.0, sqrt(4000000 / (w * h)));
    codec = await descriptor.instantiateCodec(
      targetWidth: max(1, (w * scale).floor()),
      targetHeight: max(1, (h * scale).floor()),
    );
    frame = (await codec.getNextFrame()).image;
    if (frame.width * frame.height > 4000000) throw OcrFailure.oversized;
    final data = await frame.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) throw OcrFailure.invalid;
    return (
      bytes: Uint8List.sublistView(data),
      width: frame.width,
      height: frame.height,
    );
  } on OcrFailure {
    rethrow;
  } catch (_) {
    throw OcrFailure.invalid;
  } finally {
    frame?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

int _gray(int r, int g, int b) => (77 * r + 150 * g + 29 * b + 128) >> 8;

/// Premultiplied RGBA over white. Run on the recognition isolate.
Raster grayscale(Raster image) {
  final bytes = image.bytes;
  final pixels = Uint8List(image.width * image.height);
  for (var i = 0, j = 0; i < pixels.length; i++, j += 4) {
    pixels[i] = min(
      255,
      _gray(bytes[j], bytes[j + 1], bytes[j + 2]) + 255 - bytes[j + 3],
    );
  }
  return (bytes: pixels, width: image.width, height: image.height);
}

/// Strict classic TIFF subset, first IFD only. No recursive metadata walks,
/// unknown decompressor allocations or unbounded lists of strip offsets.
Raster decodeTiff(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final endian = bytes[0] == 73 ? Endian.little : Endian.big;
  int word(int i) => data.getUint16(i, endian);
  int long(int i) => data.getUint32(i, endian);
  final start = long(4), count = word(start);
  if (count > 256 || start < 8 || start + 2 + count * 12 + 4 > bytes.length) {
    throw OcrFailure.invalid;
  }
  final tags = <int, int>{};
  for (var i = 0; i < count; i++) {
    final p = start + 2 + 12 * i;
    final key = word(p);
    if (tags.containsKey(key)) throw OcrFailure.invalid;
    tags[key] = p;
  }
  int field(int key, {int index = 0, int? fallback, int expected = 1}) {
    final p = tags[key];
    if (p == null) {
      if (fallback != null) return fallback;
      throw OcrFailure.invalid;
    }
    final type = word(p + 2);
    if ((type != 3 && type != 4) ||
        long(p + 4) != expected ||
        index >= expected) {
      throw OcrFailure.unsupported;
    }
    final size = type == 3 ? 2 : 4;
    final pos = (size * expected <= 4 ? p + 8 : long(p + 8)) + size * index;
    return size == 2 ? word(pos) : long(pos);
  }

  final w = field(256), h = field(257);
  _checkSize(w, h);
  if (w * h > 4000000) throw OcrFailure.oversized;
  final channels = field(277, fallback: 1), photo = field(262);
  final orientation = field(274, fallback: 1);
  if (field(259, fallback: 1) != 1 ||
      field(284, fallback: 1) != 1 ||
      field(317, fallback: 1) != 1 ||
      orientation < 1 ||
      orientation > 8 ||
      !(channels == 1 && photo <= 1 || channels == 3 && photo == 2)) {
    throw OcrFailure.unsupported;
  }
  for (var i = 0; i < channels; i++) {
    if (field(258, index: i, expected: channels) != 8) {
      throw OcrFailure.unsupported;
    }
  }
  final rows = field(278, fallback: h);
  if (rows == 0) throw OcrFailure.invalid;
  final strips = (h + rows - 1) ~/ rows;
  final pixels = Uint8List(w * h);
  for (var strip = 0; strip < strips; strip++) {
    var p = field(273, index: strip, expected: strips);
    final n = field(279, index: strip, expected: strips);
    final first = strip * rows, end = min(first + rows, h);
    if (n != (end - first) * w * channels || p + n > bytes.length) {
      throw OcrFailure.invalid;
    }
    for (var y = first; y < end; y++) {
      for (var x = 0; x < w; x++, p += channels) {
        final v = channels == 1
            ? bytes[p]
            : _gray(bytes[p], bytes[p + 1], bytes[p + 2]);
        final u = switch (orientation) {
          2 || 3 || 7 || 8 => w - 1 - x,
          _ => x,
        };
        final t = switch (orientation) {
          3 || 4 || 6 || 7 => h - 1 - y,
          _ => y,
        };
        pixels[orientation >= 5 ? u * h + t : t * w + u] = photo == 0
            ? 255 - v
            : v;
      }
    }
  }
  return (
    bytes: pixels,
    width: orientation >= 5 ? h : w,
    height: orientation >= 5 ? w : h,
  );
}
