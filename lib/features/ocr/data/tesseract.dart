import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:pointycastle/digests/sha256.dart';

import '../domain/recognizer.dart';
import 'image_decoder.dart';

typedef _Init = Pointer<Void> Function(Pointer<Uint8>, Int32, Pointer<Utf8>);
typedef _Read = Int32 Function(
  Pointer<Void>,
  Pointer<Uint8>,
  Int32,
  Int32,
  Int32,
  Pointer<Utf8>,
  Int32,
);
typedef _Close = Void Function(Pointer<Void>);

/// Private to one isolate. No native pointer or platform path in a reply.
final class _Bindings {
  _Bindings(DynamicLibrary library, Uint8List model) {
    final digest = SHA256Digest()
        .process(model)
        .map((v) => v.toRadixString(16).padLeft(2, '0'))
        .join();
    if (digest !=
        '7d4322bd2a7749724879683fc3912cb542f19906c83bcc1a52132556427170b2') {
      throw OcrFailure.engine;
    }
    final init = library
        .lookupFunction<
          _Init,
          Pointer<Void> Function(Pointer<Uint8>, int, Pointer<Utf8>)
        >('seekspan_init');
    _read = library
        .lookupFunction<
          _Read,
          int Function(
            Pointer<Void>,
            Pointer<Uint8>,
            int,
            int,
            int,
            Pointer<Utf8>,
            int,
          )
        >('seekspan_read');
    _close = library.lookupFunction<_Close, void Function(Pointer<Void>)>(
      'seekspan_close',
    );
    _api = using((arena) {
      final data = arena<Uint8>(model.length);
      data.asTypedList(model.length).setAll(0, model);
      return init(data, model.length, language.toNativeUtf8(allocator: arena));
    });
    if (_api == nullptr) throw OcrFailure.engine;
  }
  late final Pointer<Void> _api;
  late final int Function(
    Pointer<Void>,
    Pointer<Uint8>,
    int,
    int,
    int,
    Pointer<Utf8>,
    int,
  )
  _read;
  late final void Function(Pointer<Void>) _close;

  Recognition recognize(Raster image) => using((arena) {
    const capacity = 16385;
    final pixels = arena<Uint8>(image.bytes.length);
    pixels.asTypedList(image.bytes.length).setAll(0, image.bytes);
    final out = arena<Uint8>(capacity).cast<Utf8>();
    final confidence = _read(
      _api,
      pixels,
      image.width,
      image.height,
      image.bytes.length,
      out,
      capacity,
    );
    if (confidence < 0 || confidence > 100) throw OcrFailure.recognition;
    return (text: out.toDartString(), confidence: confidence);
  });

  void close() => _close(_api);
}

Future<void> _serve((SendPort, String, Uint8List) start) async {
  final (reply, path, model) = start;
  final port = ReceivePort();
  _Bindings? api;
  DynamicLibrary? library;
  try {
    library = DynamicLibrary.open(path);
    api = _Bindings(library, model);
    reply.send(port.sendPort);
    await for (final command in port) {
      if (command == null) break;
      try {
        final raster = command is Uint8List
            ? decodeTiff(command)
            : grayscale(command as Raster);
        reply.send(api.recognize(raster));
      } on OcrFailure catch (failure) {
        reply.send(failure);
      } catch (_) {
        reply.send(OcrFailure.invalid);
      }
    }
  } catch (_) {
    reply.send(OcrFailure.engine);
  } finally {
    port.close();
    api?.close();
    library?.close();
  }
}

/// One caller, one outstanding image. A close drains native work. Killing an
/// isolate while FFI owns resources would bypass its cleanup.
class Tesseract implements Recognizer {
  Tesseract({this.libraryPath});
  final String? libraryPath;
  final _port = ReceivePort();
  late final _replies = StreamIterator<dynamic>(_port);
  SendPort? _worker;
  bool _closed = false, _busy = false;
  Future<Object> _next() async {
    if (!await _replies.moveNext() || _replies.current == null) {
      _worker = null;
      throw OcrFailure.engine;
    }
    final value = _replies.current;
    if (value is OcrFailure) throw value;
    return value as Object;
  }

  @override
  Future<void> initialize() async {
    if (_closed || _busy) throw OcrFailure.engine;
    if (_worker != null) return;
    _busy = true;
    try {
      final path =
          libraryPath ??
          (Platform.isWindows
              ? File(Platform.resolvedExecutable).parent.uri
                    .resolve('seekspan_ocr.dll')
                    .toFilePath()
              : 'libseekspan_ocr.so');
      final model = await rootBundle.load('assets/ocr/eng.traineddata');
      await Isolate.spawn(
        _serve,
        (_port.sendPort, path, Uint8List.sublistView(model)),
        onExit: _port.sendPort,
        onError: _port.sendPort,
        debugName: 'seekspan-ocr',
      );
      _worker = await _next() as SendPort;
    } catch (_) {
      _closed = true;
      _port.close();
      throw OcrFailure.engine;
    } finally {
      _busy = false;
    }
  }

  @override
  Future<Recognition> recognize(Uint8List bytes, String extension) async {
    checkHeader(bytes, extension);
    if (_closed || _busy || _worker == null) throw OcrFailure.engine;
    _busy = true;
    try {
      _worker!.send(isTiff(extension) ? bytes : await decodeRaster(bytes));
      return await _next() as Recognition;
    } finally {
      _busy = false;
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    if (_busy) throw StateError('Await the current image before closing.');
    _closed = true;
    try {
      if (_worker != null) {
        _worker!.send(null);
        while (await _replies.moveNext() && _replies.current != null) {}
      }
    } finally {
      _worker = null;
      _port.close();
    }
  }
}
