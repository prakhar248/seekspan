import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../security/identity/identity.dart';
import 'endpoint.dart';
import 'protocol/diagnostic_http.dart';

typedef PublicOffer = ({String attempt, PublicBundle bundle});

/// One user-initiated, address-scoped public exchange. UDP never carries a
/// decision or secret and has no access to the TLS listener or trust store.
final class PublicExchange {
  PublicExchange(this.local, this.remote, this.offer);
  final LanEndpoint local, remote;
  final PublicOffer offer;
  RawDatagramSocket? _socket;
  Timer? _retry;
  final _reply = Completer<String>();
  bool _closed = false;
  static const lifetime = Duration(seconds: 45);
  static const maxBytes = PublicBundle.maxBytes + 37;

  Future<PublicOffer> run() async {
    if (!local.permits(remote.address)) throw const FormatException();
    final bytes = ascii.encode('${offer.attempt}\n${offer.bundle.encode()}');
    final socket = await RawDatagramSocket.bind(
      local.address,
      local.port,
      reuseAddress: false,
    );
    if (_closed) {
      socket.close();
      throw const FormatException();
    }
    _socket = socket;
    socket.writeEventsEnabled = false;
    void send() {
      try {
        socket.send(bytes, remote.address, remote.port);
      } catch (_) {
        close();
      }
    }

    var budget = 8;
    try {
      socket.listen(
        (event) {
          if (_closed || event != RawSocketEvent.read || _reply.isCompleted) {
            return;
          }
          final Datagram? packet;
          try {
            packet = socket.receive();
          } on SocketException {
            // A peer may still be opening its UDP port.
            return;
          }
          if (--budget <= 0) socket.readEventsEnabled = false;
          if (packet == null ||
              packet.address != remote.address ||
              packet.port != remote.port ||
              packet.data.length > maxBytes ||
              packet.data.length <= 37 ||
              packet.data[36] != 10) {
            return;
          }
          socket.readEventsEnabled = false;
          _reply.complete(String.fromCharCodes(packet.data));
        },
        onError: (_) => close(),
        onDone: close,
      );
      _retry = Timer.periodic(const Duration(seconds: 1), (_) {
        if (_closed || _reply.isCompleted) return;
        budget = 8;
        socket.readEventsEnabled = true;
        send();
      });
      send();
      final text = await _reply.future.timeout(lifetime);
      if (_closed) throw const SocketException("Exchange closed");
      final attempt = text.substring(0, 36);
      if (!DiagnosticHttp.uuid.hasMatch(attempt) || attempt == offer.attempt) {
        throw BundleFailure.invalid;
      }
      final bundle = await PublicBundle.import(
        text.substring(37),
        offer.bundle.id,
      );
      if (_closed) throw const FormatException();
      send();
      return (attempt: attempt, bundle: bundle);
    } finally {
      close();
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _retry?.cancel();
    _socket?.close();
    if (_socket != null && !_reply.isCompleted) _reply.complete('');
  }
}
