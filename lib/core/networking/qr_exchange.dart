import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../security/identity/identity.dart';
import 'endpoint.dart';
import 'protocol/diagnostic_http.dart';
import 'protocol/qr_invitation.dart';
import 'public_exchange.dart';

/// Directed public cards only. Neither the QR token nor its proof is supplied
/// to the datagram layer. Bound decoding to one operation and eight reads/s.
final class QrExchange {
  QrExchange(this.local);
  final LanEndpoint local;
  RawDatagramSocket? _socket;
  Timer? _timer;
  bool _closed = false;
  final _received = Completer<PublicOffer?>();
  static const maxBytes = PublicBundle.maxBytes + 77;

  Future<void> _open(
    Future<void> Function(Datagram) handle,
    void Function() failed, [
    void Function()? retry,
  ]) async {
    // close() can return before the OS releases the previous UDP binding.
    // Keep the port exclusive and retry only address-in-use errors.
    late final RawDatagramSocket socket;
    for (var attempt = 0; ; attempt++) {
      if (_closed) return;
      try {
        socket = await RawDatagramSocket.bind(
          local.address,
          local.port,
          reuseAddress: false,
        );
        break;
      } on SocketException catch (error) {
        final code = error.osError?.errorCode;
        final inUse =
            (Platform.isWindows && code == 10048) ||
            ((Platform.isLinux || Platform.isAndroid) && code == 98);
        if (!inUse || attempt >= 3) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }
    if (_closed) {
      socket.close();
      return;
    }
    _socket = socket;
    socket.writeEventsEnabled = false;
    var budget = 8;
    var processing = false;
    void lost() {
      if (_closed) return;
      close();
      failed();
    }

    socket.listen(
      (event) async {
        if (_closed || event != RawSocketEvent.read) return;
        if (--budget <= 0) socket.readEventsEnabled = false;
        try {
          final packet = socket.receive();
          if (processing ||
              packet == null ||
              !local.permits(packet.address) ||
              packet.data.length <= 77 ||
              packet.data.length > maxBytes ||
              (!local.address.isLoopback && packet.port != QrInvitation.port)) {
            return;
          }
          processing = true;
          try {
            await handle(packet);
          } finally {
            processing = false;
          }
        } catch (_) {
          // Invalid packets and transient ICMP errors cannot end the session.
        }
      },
      onError: (_) => lost(),
      onDone: lost,
    );
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_closed) return;
      budget = 8;
      socket.readEventsEnabled = true;
      retry?.call();
    });
  }

  void _send(String text, LanEndpoint remote) {
    if (_closed) return;
    try {
      _socket?.send(ascii.encode(text), remote.address, remote.port);
    } on SocketException {
      // A lost datagram is handled by a bounded client retry.
    }
  }

  Future<void> host(
    String session,
    PublicBundle identity,
    String? Function(LanEndpoint, PublicOffer) admit,
    void Function() failed,
  ) {
    var remaining = 16;
    return _open((packet) async {
      final text = String.fromCharCodes(packet.data);
      if (!text.startsWith('Q1\n$session\n') || text[76] != '\n') return;
      final client = text.substring(40, 76);
      if (!DiagnosticHttp.uuid.hasMatch(client)) return;
      if (remaining-- <= 0) {
        failed();
        return;
      }
      final remote = local.address.isLoopback
          ? LanEndpoint.loopback(packet.port)
          : LanEndpoint.parse('${packet.address.address}:${packet.port}');
      final bundle = await PublicBundle.import(text.substring(77), identity.id);
      if (_closed) return;
      final challenge = admit(remote, (attempt: client, bundle: bundle));
      if (challenge != null) {
        _send('R1\n$challenge\n$client\n${identity.encode()}', remote);
      }
    }, failed);
  }

  Future<PublicOffer> request(
    String session,
    LanEndpoint remote,
    PublicOffer offer,
  ) async {
    if (!local.permits(remote.address)) throw QrFailure.scope;
    final text = 'Q1\n$session\n${offer.attempt}\n${offer.bundle.encode()}';
    void send() => _send(text, remote);
    try {
      await _open(
        (packet) async {
          if (packet.address != remote.address ||
              packet.port != remote.port ||
              _received.isCompleted) {
            return;
          }
          final text = String.fromCharCodes(packet.data);
          if (!text.startsWith('R1\n') ||
              !text.startsWith('\n${offer.attempt}\n', 39)) {
            return;
          }
          final challenge = text.substring(3, 39);
          if (!DiagnosticHttp.uuid.hasMatch(challenge) ||
              challenge == offer.attempt) {
            return;
          }
          final bundle = await PublicBundle.import(
            text.substring(77),
            offer.bundle.id,
          );
          if (!_closed && !_received.isCompleted) {
            _received.complete((attempt: challenge, bundle: bundle));
          }
        },
        close,
        send,
      );
      send();
      final answer = await _received.future.timeout(const Duration(seconds: 6));
      if (answer == null) throw QrFailure.unavailable;
      return answer;
    } finally {
      close();
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    _socket?.close();
    if (!_received.isCompleted) _received.complete(null);
  }
}
