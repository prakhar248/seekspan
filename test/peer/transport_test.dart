import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/networking/endpoint.dart';
import 'package:seekspan/core/networking/protocol/diagnostic_http.dart';
import 'package:seekspan/core/networking/transport/diagnostic_transport.dart';
import 'package:seekspan/core/security/identity/identity.dart';

import 'memory_store.dart';

Future<LanEndpoint> _free() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final result = LanEndpoint.loopback(s.port);
  await s.close();
  return result;
}

void main() {
  final store = MemoryStore();
  late DiagnosticCertificate a, b, other;
  late DiagnosticTransport server, client;
  late LanEndpoint endpoint;
  setUpAll(() async {
    a = await DiagnosticCertificate.issue(store);
    b = await DiagnosticCertificate.issue(MemoryStore());
    other = await DiagnosticCertificate.issue(MemoryStore());
  });
  tearDownAll(() {
    a.dispose();
    b.dispose();
    other.dispose();
  });

  DiagnosticTransport caller({
    DiagnosticCertificate? identity,
    Uint8List? pin,
    int? port,
  }) {
    final c = DiagnosticTransport(
      LanEndpoint.loopback(1),
      port == null ? endpoint : LanEndpoint.loopback(port),
      identity ?? b,
      pin ?? a.der,
      deadline: const Duration(seconds: 1),
    );
    addTearDown(c.close);
    return c;
  }

  setUp(() async {
    endpoint = await _free();
    server = DiagnosticTransport(
      endpoint,
      LanEndpoint.loopback(1),
      a,
      b.der,
      deadline: const Duration(seconds: 1),
    );
    addTearDown(server.close);
    await server.listen();
    client = caller();
  });

  test('TLS 1.3 with an independently provisioned leaf on each side', () async {
    await client.ping();
    await client.ping();
    expect(server.completedRequests, 2);
    expect(client.outgoing, 0);
  });

  test(
    'another self-signed server with the same DNS name is rejected',
    () async {
      await expectLater(
        caller(pin: other.der).ping(),
        throwsA(TransportFailure.authentication),
      );
      expect(server.completedRequests, 0);
    },
  );

  test('unexpected client gets no application reply', () async {
    await expectLater(
      caller(identity: other).ping(),
      throwsA(isA<TransportFailure>()),
    );
    expect(server.completedRequests, 0);
  });

  test(
    'renewal keeps the ID but requires fresh certificate provisioning',
    () async {
      final renewed = await DiagnosticCertificate.issue(store);
      addTearDown(renewed.dispose);
      expect(renewed.identity.deviceId, a.identity.deviceId);
      expect(renewed.der, isNot(a.der));
      await expectLater(
        caller(pin: renewed.der).ping(),
        throwsA(TransportFailure.authentication),
      );
      expect(server.completedRequests, 0);
    },
  );

  Future<SecureSocket> secure(
    Socket tcp, {
    bool certificate = true,
    String host = DiagnosticCertificate.host,
  }) async {
    final c = SecurityContext()
      ..setTrustedCertificatesBytes(pemBytes('CERTIFICATE', a.der));
    if (certificate) b.install(c);
    final tls = await SecureSocket.secure(tcp, context: c, host: host);
    addTearDown(tls.destroy);
    return tls;
  }

  Future<SecureSocket> connect() async =>
      secure(await Socket.connect(endpoint.address, endpoint.port));

  Future<void> expectNoReplyWithoutCertificate(Uint8List payload) async {
    final tcp = await Socket.connect(endpoint.address, endpoint.port);
    final data = <int>[];
    try {
      final s = await secure(tcp, certificate: false);
      s.add(payload);
      // Rejection can fail both the read stream and the write sink. close()
      // returns the sink's done future and leaves the read half open.
      await Future.wait<void>([s.forEach(data.addAll), s.close()])
          .timeout(const Duration(seconds: 2));
    } on TlsException {
      // TLS 1.3 can deliver the rejection alert after the client handshake.
    } on SocketException {
      // The server can also reset the connection during the write.
    }
    expect(data, isEmpty);
    expect(server.completedRequests, 0);
  }

  test(
    'missing client identity yields no bytes even after client-side handshake',
    () => expectNoReplyWithoutCertificate(DiagnosticHttp.ping(requestId())),
  );

  test('missing client identity is rejected with a pending write', () async {
    // Exceed a single TLS record so rejection can interrupt a buffered write.
    await expectNoReplyWithoutCertificate(Uint8List(64 * 1024));
  });

  test('the expected leaf cannot bypass a wrong DNS name', () async {
    final tcp = await Socket.connect(endpoint.address, endpoint.port);
    await expectLater(
      secure(tcp, host: 'different.invalid'),
      throwsA(isA<HandshakeException>()),
    );
  });

  for (final (bad, code) in [
    ('/v2/ping', 'unsupported_version'),
    ('/v1/search', 'invalid_request'),
    ('/v1/files', 'invalid_request'),
    ('malformed', 'invalid_request'),
    ('oversize', 'limit_exceeded'),
    ('headers', 'limit_exceeded'),
    ('smuggling', 'invalid_request'),
  ]) {
    test(
      'authenticated $bad yields a bounded error without echoing input',
      () async {
        final s = await connect();
        final id = requestId();
        final message = ascii.decode(DiagnosticHttp.ping(id));
        s.add(
          ascii.encode(switch (bad) {
            'malformed' => message.replaceFirst('ping"', 'oops"'),
            'oversize' => message.replaceFirst('Length: 15', 'Length: 257'),
            'headers' => 'a' * 1025,
            'smuggling' => message.replaceFirst(
              'Connection:',
              'Transfer-Encoding: chunked\r\nConnection:',
            ),
            _ => message.replaceFirst('/v1/ping', bad),
          }),
        );
        final reply = await ascii.decoder
            .bind(s)
            .join()
            .timeout(const Duration(seconds: 2));
        expect(
          reply.split('\r\n\r\n').last,
          '{"error":{"code":"$code","retryable":false}}',
        );
        expect(reply.length, lessThan(512));
        expect(server.completedRequests, 0);
      },
    );
  }

  test(
    'private addresses on different prefixes are rejected before binding',
    () {
      expect(
        () => DiagnosticTransport(
          LanEndpoint.parse('10.0.1.2:1234'),
          LanEndpoint.parse('10.0.2.3:1234'),
          a,
          b.der,
        ),
        throwsA(TransportFailure.scope),
      );
    },
  );

  test('trusted idle client times out without an application reply', () async {
    final socket = await connect();
    socket.add(ascii.encode('POST '));
    final received = await socket
        .fold<int>(0, (size, chunk) => size + chunk.length)
        .timeout(const Duration(seconds: 3));
    expect(received, 0);
    expect(server.completedRequests, 0);
    expect(server.incoming, 0);
  });

  test(
    'application shutdown cancels an in-progress outbound handshake',
    () async {
      final sink = await ServerSocket.bind(endpoint.address, 0);
      addTearDown(sink.close);
      final accepted = sink.first;
      final c = caller(port: sink.port);
      final attempt = expectLater(c.ping(), throwsA(TransportFailure.closed));
      final socket = await accepted;
      addTearDown(socket.destroy);
      await c.close();
      await attempt;
      await socket.drain<void>().timeout(const Duration(seconds: 2));
      expect(c.outgoing, 0);
    },
  );

  test('abrupt disconnect and invalid TLS leave listener usable', () async {
    final raw = await Socket.connect(endpoint.address, endpoint.port);
    raw.write('GET / HTTP/1.1\r\n\r\n');
    await raw.close();
    raw.destroy();
    (await connect()).destroy();
    await client.ping();
    expect(server.completedRequests, 1);
  });

  test('slow TCP peers expire and overflow is rejected before TLS', () async {
    final stalled = <Socket>[];
    for (var i = 0; i < 5; i++) {
      final socket = await Socket.connect(endpoint.address, endpoint.port);
      stalled.add(socket);
      addTearDown(socket.destroy);
    }
    // Four handshakes remain pending. The fifth connection is dropped
    // immediately, well before any idle deadline.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(server.incoming, DiagnosticTransport.maxIncoming);
    await Future.wait(
      stalled.map((s) async {
        try {
          await s.drain<void>();
        } on SocketException {
          /* reset */
        }
      }),
    ).timeout(const Duration(seconds: 3));
    expect(server.incoming, 0);
    await client.ping();
  });

  test('outbound handshake timeout and work admission are bounded', () async {
    final stalled = await ServerSocket.bind(endpoint.address, 0);
    addTearDown(stalled.close);
    stalled.listen((socket) {
      socket.drain<void>().whenComplete(socket.destroy);
    });
    final c = caller(port: stalled.port);
    final attempts = List.generate(
      2,
      (_) => expectLater(c.ping(), throwsA(TransportFailure.timeout)),
    );
    expect(c.outgoing, 2);
    await expectLater(c.ping(), throwsA(TransportFailure.busy));
    await Future.wait(attempts);
    expect(c.outgoing, 0);
  });

  test(
    'active shutdown closes pending handshake and allows port rebind',
    () async {
      final s = await Socket.connect(endpoint.address, endpoint.port);
      addTearDown(s.destroy);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.incoming, 1);
      await Future.wait([server.close(), server.close()]);
      expect(server.incoming, 0);
      await s.drain<void>().timeout(const Duration(seconds: 1));
      final replacement = await ServerSocket.bind(
        endpoint.address,
        endpoint.port,
      );
      await replacement.close();
      await expectLater(server.ping(), throwsA(TransportFailure.closed));
    },
  );
}
