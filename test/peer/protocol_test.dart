import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/networking/protocol/diagnostic_http.dart';

void main() {
  test('every split of one request yields the same correlated pong', () {
    final id = requestId();
    final bytes = DiagnosticHttp.ping(id);
    for (int i = 0; i < bytes.length; i++) {
      final request = DiagnosticHttp.request();
      expect(request.add(bytes.sublist(0, i)), isFalse);
      expect(request.add(bytes.sublist(i)), isTrue);
      final reply = request.pong();
      expect(DiagnosticHttp.response(id).add(reply), isTrue);
      expect(ascii.decode(reply).split('\r\n\r\n').last, '{"type":"pong"}');
    }
  });

  test(
    'wrong response ID, malformed body, duplicate headers and excess bytes',
    () {
      final id = requestId();
      final request = DiagnosticHttp.request()..add(DiagnosticHttp.ping(id));
      final valid = ascii.decode(request.pong());
      for (final bad in [
        valid.replaceFirst(id, requestId()),
        valid.replaceFirst('"pong"', 'null  '),
        valid.replaceFirst('application/json', 'text/html'),
        valid.replaceFirst('Length: 15', 'Length: 15\r\nContent-Length: 15'),
        valid.replaceFirst('Length: 15', 'Length: -1'),
        valid.replaceFirst('Length: 15', 'Length: 015'),
        '$valid$valid',
      ]) {
        expect(
          () => DiagnosticHttp.response(id).add(ascii.encode(bad)),
          throwsA(ProtocolFailure.invalid),
        );
      }
    },
  );

  test('response length is capped before waiting for the body', () {
    final id = requestId();
    final request = DiagnosticHttp.request()..add(DiagnosticHttp.ping(id));
    final oversized = ascii
        .decode(request.pong())
        .replaceFirst('Length: 15', 'Length: 257');
    expect(
      () => DiagnosticHttp.response(id).add(ascii.encode(oversized)),
      throwsA(ProtocolFailure.limit),
    );
    expect(
      () => DiagnosticHttp.response(id).add(Uint8List(1281)),
      throwsA(ProtocolFailure.limit),
    );
  });

  test(
    'pairing frames bind request route, direction, identities and request UUID',
    () {
      final id = requestId();
      final msg = PairMessage(
        PairAction.confirm,
        'a' * 64,
        'b' * 64,
        requestId(),
        requestId(),
      );
      final request = DiagnosticHttp.peerRequest(id, msg);
      expect(
        () => DiagnosticHttp.request().add(request),
        throwsA(ProtocolFailure.invalid),
      );
      final frame = DiagnosticHttp.request(production: true);
      expect(frame.add(request), isTrue);
      final response = frame.reply(msg.withAction(PairAction.committed));
      expect(
        () => DiagnosticHttp.response(
          requestId(),
          production: true,
          pair: true,
        ).add(response),
        throwsA(ProtocolFailure.invalid),
      );
      expect(
        () => DiagnosticHttp.response(id, production: true).add(response),
        throwsA(ProtocolFailure.invalid),
      );
      expect(
        DiagnosticHttp.response(id, production: true, pair: true).add(response),
        isTrue,
      );
      for (final bad in [
        msg.withAction(PairAction.committed).encode(),
        msg.encode().replaceFirst(msg.to, msg.from),
        msg.encode().replaceFirst(msg.receiver, msg.sender),
        msg.encode().replaceFirst(msg.sender, 'invalid'),
        '${msg.encode()} ',
        '[]',
      ]) {
        expect(
          () => PairMessage.parse(bad, reply: false),
          throwsA(ProtocolFailure.invalid),
        );
      }
    },
  );
}
