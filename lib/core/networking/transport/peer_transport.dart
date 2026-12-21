part of 'diagnostic_transport.dart';

/// Each approval and trust transition creates a distinct admission. Never
/// upgrade an accepted socket to a different role, even with the same DER.
final class PeerPin {
  PeerPin(this.bundle, {required this.trusted}) : provisional = false;
  PeerPin.bootstrap(this.bundle) : trusted = false, provisional = true;
  final bool provisional;
  final PublicBundle bundle;
  final bool trusted;
}

/// Only the inbound transport can mint this after exact TLS verification.
/// Retaining the public pin, or this object after close, conveys no authority.
final class AuthenticatedPeer {
  AuthenticatedPeer._(this.pin, this._check);
  final PeerPin pin;
  final void Function() _check;

  bool get live {
    try {
      _check();
      return pin.trusted;
    } catch (_) {
      return false;
    }
  }
}

abstract interface class PeerPolicy {
  List<PeerPin> pinsFor(InternetAddress source);
  Future<PairAction> receive(PeerPin pin, PairMessage message);
  void authenticated(PeerPin pin);
}

/// Frame the complete reply first. The handler alone decides whether to
/// invoke the synchronous submission after its final live authorization.
typedef SearchHandler = Future<void> Function(
  AuthenticatedPeer,
  SearchRequest,
  void Function() Function(SearchReply) prepare,
);

final class SearchCancellation {
  bool _cancelled = false;
  bool get cancelled => _cancelled;
  void Function()? _abort;
  void cancel() {
    _cancelled = true;
    _abort?.call();
  }
}

final class _SearchCall {
  _SearchCall(this.request, this.cancel);
  final SearchRequest request;
  final SearchCancellation cancel;
  SearchReply? result;
}

final class PeerTransport {
  SearchHandler? onSearch;
  RetrievalHandler? onRetrieve;
  PeerTransport(this.local, this._certificate, this._policy, this.onLost);
  final LanEndpoint local;
  final PeerCertificate _certificate;
  final PeerPolicy _policy;
  final void Function() onLost;
  final _active = <_Connection>{};

  // Exercise authorization on a real verified socket in integration tests.
  // No response data comes from this hook. Production ping has no grant check.
  @visibleForTesting
  Future<void> Function(AuthenticatedPeer)? inspectInboundPing;
  RawServerSocket? _listener;
  Timer? _watch;
  bool _closed = false;
  static const deadline = Duration(seconds: 3);
  int get incoming => _active.where((c) => c.server).length;
  int get outgoing => _active.length - incoming;

  Future<void> listen() async {
    final nic = await local.interface();
    if (nic == null || _closed) throw TransportFailure.scope;
    final server = await RawServerSocket.bind(
      local.address,
      local.port,
      backlog: DiagnosticTransport.maxIncoming,
    );
    if (_closed) {
      await server.close();
      throw TransportFailure.closed;
    }
    _listener = server;
    var budget = 12;
    server.listen(
      (raw) {
        try {
          if (!_closed &&
              budget > 0 &&
              incoming < DiagnosticTransport.maxIncoming &&
              local.permits(raw.remoteAddress)) {
            final pins = _policy.pinsFor(raw.remoteAddress);
            if (pins.isNotEmpty) {
              budget--;
              final c = _Connection(raw);
              _active.add(c);
              unawaited(_serve(c, pins, raw.remoteAddress));
              return;
            }
          }
        } catch (_) {
          /* a reset before admission */
        }
        raw.close();
      },
      onDone: _lost,
      onError: (_) => _lost(),
    );
    var checking = false;
    _watch = Timer.periodic(const Duration(seconds: 1), (_) async {
      budget = 12;
      if (checking) return;
      checking = true;
      try {
        if (!_certificate.bundle.validAt(DateTime.now()) ||
            (await local.interface())?.index != nic.index) {
          _lost();
        }
      } catch (_) {
        _lost();
      } finally {
        checking = false;
      }
    });
  }

  void _lost() {
    if (_closed) return;
    onLost();
    if (!_closed) unawaited(close());
  }

  void _check(_Connection c, PeerPin pin, InternetAddress address) {
    if (c.cancelled) throw c.stopReason!;
    if (_closed ||
        !_certificate.bundle.validAt(DateTime.now()) ||
        !_policy.pinsFor(address).contains(pin)) {
      throw TransportFailure.authentication;
    }
  }

  Future<void> _serve(
    _Connection c,
    List<PeerPin> pins,
    InternetAddress source,
  ) async {
    try {
      final socket = await c.authenticate(
        [for (final p in pins) p.bundle.der],
        _certificate.install,
        PublicBundle.host,
        deadline,
      );
      final der = socket.peerCertificate!.der;
      final pin = pins.singleWhere((p) => _equal(p.bundle.der, der));
      _check(c, pin, source);
      c.arm(deadline);
      await c.bound(_exchange(c, pin, source, null, null), _transferLimit);
    } catch (_) {
      // No error oracle, raw errors or input logging.
    } finally {
      c.finish();
      _active.remove(c);
    }
  }

  Future<PairAction?> send(
    LanEndpoint remote,
    PeerPin pin, {
    PairMessage? message,
    PairMessage Function()? claim,
  }) => _send(remote, pin, message: message, claim: claim);

  Future<SearchReply> search(
    LanEndpoint remote,
    PeerPin pin,
    SearchRequest request,
    SearchCancellation cancel,
  ) async {
    final call = _SearchCall(request, cancel);
    await _send(remote, pin, search: call);
    return call.result!;
  }

  Future<PairAction?> _send(
    LanEndpoint remote,
    PeerPin pin, {
    PairMessage? message,
    PairMessage Function()? claim,
    _SearchCall? search,
    _Download? download,
  }) async {
    final cancel = search?.cancel ?? download?.cancel;
    if (_closed || cancel?.cancelled == true) {
      throw TransportFailure.closed;
    }
    if (!local.permits(remote.address)) throw TransportFailure.scope;
    if (outgoing >= DiagnosticTransport.maxOutgoing) {
      throw TransportFailure.busy;
    }
    if (pin.provisional != (claim != null) ||
        (message == null && !pin.trusted && claim == null) ||
        message?.action == PairAction.claim) {
      throw TransportFailure.authentication;
    }
    final c = _Connection(null);
    cancel?._abort = c.cancel;
    _active.add(c);
    try {
      _check(c, pin, remote.address);
      await c.bound(c.connect(local, remote), deadline);
      _check(c, pin, remote.address);
      await c.authenticate(
        [pin.bundle.der],
        _certificate.install,
        PublicBundle.host,
        deadline,
      );
      _check(c, pin, remote.address);
      // No proof construction or transmission before authenticated, exact DER.
      if (claim != null) {
        message = claim();
        if (message.action != PairAction.claim) throw TransportFailure.protocol;
        _check(c, pin, remote.address);
      }
      final result = await c.bound(
        _exchange(
          c,
          pin,
          remote.address,
          download?.id ?? requestId(),
          message,
          search,
          download,
        ),
        download == null ? deadline : _transferLimit,
      );
      _check(c, pin, remote.address);
      return result;
    } on FileFailure {
      rethrow;
    } on TransportFailure {
      rethrow;
    } on ProtocolFailure {
      throw TransportFailure.protocol;
    } on TlsException {
      throw TransportFailure.authentication;
    } catch (_) {
      throw TransportFailure.disconnected;
    } finally {
      cancel?._abort = null;
      c.finish();
      _active.remove(c);
    }
  }

  Future<PairAction?> _exchange(
    _Connection c,
    PeerPin pin,
    InternetAddress address,
    String? id,
    PairMessage? sent, [
    _SearchCall? search,
    _Download? download,
  ]) async {
    final socket = c.secure!;
    final io = _PeerIO(c);
    final frame = id == null
        ? DiagnosticHttp.request(production: true)
        : DiagnosticHttp.response(
            id,
            production: true,
            pair: sent != null,
            expectedSearch: search?.request,
          );
    void write(Uint8List data) {
      if (c.cancelled || _closed || socket.write(data) != data.length) {
        throw TransportFailure.disconnected;
      }
    }

    if (download != null) {
      c.arm(_idleLimit);
      write(DiagnosticHttp.fileRequest(download.id, download.request));
      while (true) {
        final bytes = await io.next(transferChunk);
        _check(c, pin, address);
        if (bytes == null) break;
        c.arm(_idleLimit);
        await download.receiver.add(bytes);
      }
      download.receiver.finish();
      return null;
    }
    if (id != null) {
      write(
        search == null
            ? DiagnosticHttp.peerRequest(id, sent)
            : DiagnosticHttp.searchRequest(id, search.request),
      );
    }
    var draining = false;
    while (true) {
      final bytes = await io.next(
        DiagnosticHttp.maxHeaders + SearchReply.maxBytes + 1,
      );
      if (bytes == null) {
        if (draining) return null;
        break;
      }
      if (draining) throw ProtocolFailure.invalid;
      _check(c, pin, address);
      if (!frame.add(bytes)) continue;
      if (frame.retrieval case final request?) {
        final handler = onRetrieve;
        if (!pin.trusted || handler == null || id != null) {
          throw TransportFailure.authentication;
        }
        c.arm(_idleLimit);
        void check() => _check(c, pin, address);
        final sender = FileSender._(frame.correlation, io, check);
        io.sending = true;
        socket.readEventsEnabled = true;
        await handler(AuthenticatedPeer._(pin, check), request, sender);
        io.sending = false;
        if (!sender._started) {
          await sender.send(fileHeader(sender.id, null), () => true);
        }
        draining = true;
        socket.shutdown(SocketDirection.send);
        continue;
      }
      final msg = frame.message;
      if (frame.search case final request?) {
        final handler = onSearch;
        if (!pin.trusted || handler == null || id != null) {
          throw TransportFailure.authentication;
        }
        final connection = AuthenticatedPeer._(
          pin,
          () => _check(c, pin, address),
        );
        var submitted = false;
        await handler(connection, request, (reply) {
          final bytes = frame.searchReply(reply);
          return () {
            _check(c, pin, address);
            if (submitted) throw ProtocolFailure.invalid;
            submitted = true;
            write(bytes);
          };
        });
        if (!submitted) throw TransportFailure.closed;
        // Resume the raw event subscription during TLS drain. Waiting for
        // close inside a paused read event can stall fragmented writes.
        draining = true;
        socket.shutdown(SocketDirection.send);
        continue;
      } else if (search != null) {
        search.result = frame.result ?? (throw ProtocolFailure.invalid);
      } else if (msg == null) {
        if (!pin.trusted) throw TransportFailure.authentication;
        if (id == null && inspectInboundPing != null) {
          await inspectInboundPing!(
            AuthenticatedPeer._(pin, () => _check(c, pin, address)),
          );
          _check(c, pin, address);
        }
        // Last live authorization and enqueue happen in one isolate turn.
        if (id == null) write(frame.reply(null));
        _policy.authenticated(pin);
      } else if (id == null) {
        if (pin.provisional != (msg.action == PairAction.claim) ||
            msg.from != pin.bundle.id ||
            msg.to != _certificate.bundle.id) {
          throw ProtocolFailure.invalid;
        }
        final answer = await _policy.receive(pin, msg);
        // Only the acknowledgement may outlive consumption of this attempt.
        write(frame.reply(msg.withAction(answer)));
      } else if (sent == null ||
          sent.withAction(msg.action).encode() != msg.encode()) {
        throw ProtocolFailure.invalid;
      }
      await socket.close();
      return msg?.action;
    }
    throw TransportFailure.disconnected;
  }

  // The admission snapshot includes all accepted certificates. Invalidate
  // even in-flight handshakes whose remote leaf is not yet known.
  void invalidate() {
    for (final c in _active.toList()) {
      c.cancel(
        _closed ? TransportFailure.closed : TransportFailure.authentication,
      );
    }
  }

  Future<void> close() async {
    _closed = true;
    _watch?.cancel();
    invalidate();
    await _listener?.close();
    await Future.wait(_active.map((c) => c.done.future));
  }
}
