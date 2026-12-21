part of 'diagnostic_transport.dart';

typedef RetrievalHandler = Future<void> Function(
  AuthenticatedPeer,
  FileRequest,
  FileSender,
);
const _idleLimit = Duration(seconds: 15);
const _transferLimit = Duration(hours: 4);

/// Never expose a socket to a handler. Every partial TLS write checks the
/// original admission and synchronous policy fence in the submitting turn.
final class FileSender {
  FileSender._(this.id, this._io, this._check);
  final String id;
  final _PeerIO _io;
  final void Function() _check;
  bool _started = false;
  TransportFailure? get stopReason => _io.c.stopReason;
  Future<void> get stopped => _io.c._stop.future;
  void cancel() => _io.c.cancel();

  Future<void> send(
    Uint8List bytes,
    bool Function() allowed, {
    Future<void> Function()? refresh,
  }) async {
    _started = true;
    var offset = 0;
    while (offset < bytes.length) {
      _check();
      // Backpressure can outlast a permission sample. Never resume on the
      // strength of an earlier check, even in the middle of a chunk.
      if (!allowed() && refresh != null) {
        await refresh();
        _check();
      }
      if (_io.readable) throw TransportFailure.protocol;
      if (_io.ended) throw TransportFailure.disconnected;
      if (!allowed()) throw TransportFailure.authentication;
      final count = _io.socket.write(bytes, offset, bytes.length - offset);
      if (count > 0) {
        offset += count;
        _io.c.arm(_idleLimit);
      }
      if (offset < bytes.length) await _io.writable();
    }
  }
}

final class _Download {
  _Download(this.id, this.request, this.cancel, this.receiver);
  final String id;
  final FileRequest request;
  final SearchCancellation cancel;
  final FileReceiver receiver;
}

/// Keep the TLS event subscription running during async source work. Coalesce
/// readiness to flags, stop read notifications until the consumer asks again,
/// and request a single writable notification only after a short write.
final class _PeerIO {
  _PeerIO(this.c) : socket = c.secure! {
    socket.writeEventsEnabled = false;
    socket.listen(
      (event) {
        if (event == RawSocketEvent.read) {
          socket.readEventsEnabled = false;
          readable = true;
        } else if (event == RawSocketEvent.write) {
          _ready = true;
        } else {
          ended = true;
        }
        if (sending && (readable || ended)) {
          c.cancel(
            readable
                ? TransportFailure.protocol
                : TransportFailure.disconnected,
          );
        }
        _wake();
      },
      onError: (_) => c.cancel(TransportFailure.disconnected),
      onDone: () {
        if (sending) c.cancel(TransportFailure.disconnected);
        ended = true;
        _wake();
      },
    );
    c._stop.future.then((_) {
      ended = true;
      _wake();
    });
  }
  final _Connection c;
  final RawSecureSocket socket;
  bool sending = false;
  bool readable = false, ended = false, _ready = false;
  Completer<void>? _signal;
  void _wake() {
    _signal?.complete();
    _signal = null;
  }

  Future<void> _wait() => (_signal ??= Completer<void>()).future;

  Future<void> writable() async {
    _ready = false;
    socket.writeEventsEnabled = true;
    while (!_ready && !ended && !readable) {
      await _wait();
    }
  }

  Future<Uint8List?> next(int limit) async {
    while (true) {
      if (c.cancelled) throw c.stopReason!;
      if (ended && !readable) return null;
      if (readable) {
        readable = false;
        final b = socket.read(limit);
        if (b != null && b.isNotEmpty) return b;
        if (ended) return null;
      }
      socket.readEventsEnabled = true;
      if (!readable && !ended) await _wait();
    }
  }
}

extension FileTransport on PeerTransport {
  Future<void> retrieve(
    LanEndpoint endpoint,
    PeerPin pin,
    String id,
    FileRequest request,
    SearchCancellation cancel,
    FileReceiver receiver,
  ) async {
    if (!DiagnosticHttp.uuid.hasMatch(id)) throw FileFailure.framing;
    await _send(
      endpoint,
      pin,
      download: _Download(id, request, cancel, receiver),
    );
  }
}
