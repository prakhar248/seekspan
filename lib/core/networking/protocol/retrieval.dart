import 'dart:convert';
import 'dart:typed_data';
import 'dart:math';

enum FileFailure implements Exception {
  unavailable,
  framing,
  integrity,
  storage,
  interrupted,
  busy,
}

const transferChunk = 64 * 1024;
const maxFileBytes = 8 * 1024 * 1024 * 1024;

final class FileRequest {
  FileRequest(this.file, this.reference) {
    if (!_id.hasMatch(file) || !_id.hasMatch(reference)) {
      throw FileFailure.framing;
    }
  }
  static final _id = RegExp(r'^[a-f0-9]{32}$');
  final String file, reference;
  String encode() => jsonEncode([file, reference]);
  static FileRequest parse(String body) {
    if (body.length != 71) throw FileFailure.framing;
    final a = jsonDecode(body) as List;
    final request = FileRequest(a[0], a[1]);
    if (request.encode() != body) throw FileFailure.framing;
    return request;
  }
}

/// The request UUID doubles as transfer ID. Comparing a complete canonical
/// header binds the expected length and correlation before accepting data.
Uint8List fileHeader(String uuid, int? length) {
  if (length != null && (length < 0 || length > maxFileBytes)) {
    throw FileFailure.framing;
  }
  return ascii.encode(
    [
      length == null ? 'HTTP/1.1 404 Not Found' : 'HTTP/1.1 200 OK',
      'Content-Type: application/vnd.seekspan.file-v1',
      'Seekspan-Request-Id: $uuid',
      'Content-Length: ${length == null ? 0 : length + 32}',
      'Connection: close',
      '',
      '',
    ].join('\r\n'),
  );
}

/// Pull exactly one chunk into the storage worker at a time. Wait for EOF
/// even after the trailer, so a separate extra TLS record cannot pass.
final class FileReceiver {
  FileReceiver(String uuid, this.size, this.write)
    : _ok = fileHeader(uuid, size),
      _denied = fileHeader(uuid, null);
  final int size;
  final Future<void> Function(Uint8List) write;
  final Uint8List _ok, _denied;
  final _digest = Uint8List(32);
  final _buffer = Uint8List(transferChunk);
  int _header = 0, _received = 0, _used = 0, _tail = 0;
  bool _possible = true, _unavailable = true, _started = false;

  Future<void> add(Uint8List bytes) async {
    var i = 0;
    while (!_started && i < bytes.length) {
      final b = bytes[i++];
      _possible = _possible && b == _ok[_header];
      _unavailable = _unavailable && b == _denied[_header];
      if (!_possible && !_unavailable) throw FileFailure.framing;
      _header++;
      if (_unavailable && _header == _denied.length) {
        throw FileFailure.unavailable;
      }
      _started = _possible && _header == _ok.length;
    }
    while (i < bytes.length && _received < size) {
      final n = min(
        bytes.length - i,
        min(size - _received, transferChunk - _used),
      );
      _buffer.setRange(_used, _used + n, bytes, i);
      i += n;
      _used += n;
      _received += n;
      if (_used == transferChunk || _received == size) {
        await write(Uint8List.sublistView(_buffer, 0, _used));
        _used = 0;
      }
    }
    if (bytes.length - i > 32 - _tail) throw FileFailure.framing;
    _digest.setRange(_tail, _tail + bytes.length - i, bytes, i);
    _tail += bytes.length - i;
  }

  Uint8List finish() {
    if (!_started || _received != size || _tail != 32) {
      throw FileFailure.framing;
    }
    return _digest;
  }
}
