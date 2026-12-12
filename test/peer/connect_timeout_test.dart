import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/networking/endpoint.dart';
import 'package:seekspan/core/networking/transport/diagnostic_transport.dart';
import 'package:seekspan/core/security/identity/identity.dart';

import 'memory_store.dart';

void main() {
  testWidgets('TCP deadline expires before the OS can deliver connect', (
    tester,
  ) async {
    // Advance only the application clock. No external address, firewall
    // manipulation or dependency on a particular network's drop policy.
    final fixture = (await tester.runAsync(() async {
      final local = await DiagnosticCertificate.issue(MemoryStore());
      final peer = await DiagnosticCertificate.issue(MemoryStore());
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((socket) => socket.destroy());
      return (local: local, peer: peer, server: server);
    }))!;
    final client = DiagnosticTransport(
      LanEndpoint.loopback(1),
      LanEndpoint.loopback(fixture.server.port),
      fixture.local,
      fixture.peer.der,
    );
    try {
      final outcome = expectLater(
        client.ping(),
        throwsA(TransportFailure.timeout),
      );
      expect(client.outgoing, 1);
      await tester.pump(const Duration(seconds: 4));
      await outcome;
      expect(client.outgoing, 0);
    } finally {
      await client.close();
      await tester.runAsync(() async {
        await fixture.server.close();
        fixture.local.dispose();
        fixture.peer.dispose();
      });
    }
  });
}
