import 'dart:io';

import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/core/networking/endpoint.dart';
import 'package:seekspan/core/networking/protocol/diagnostic_http.dart';
import 'package:seekspan/core/networking/public_exchange.dart';
import 'package:seekspan/core/networking/transport/diagnostic_transport.dart';
import 'package:seekspan/core/security/identity/identity.dart';
import 'package:seekspan/features/devices/application/pairing_policy.dart';
import 'package:seekspan/features/devices/data/peer_registry.dart';
import 'package:seekspan/features/devices/application/qr_pairing.dart';

import 'memory_store.dart';

Future<LanEndpoint> free() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final result = LanEndpoint.loopback(s.port);
  await s.close();
  return result;
}

class PeerLab {
  PeerLab(this.path);
  final String path;
  final identity = DeviceIdentityService(MemoryStore());
  late DatabaseService db;
  late PeerRegistry registry;
  late PairingPolicy policy;
  late QrPairing qr;
  late PeerCertificate cert;
  late PeerTransport transport;
  late LanEndpoint endpoint;
  Duration elapsed = Duration.zero;
  String get id => cert.bundle.id;
  PublicOffer get offer => (attempt: requestId(), bundle: cert.bundle);
  Future<void> open() async {
    db = await DatabaseService.open(databasePath: path);
    registry = PeerRegistry(db);
    cert = await registry.openLocal(identity);
    policy = PairingPolicy(
      registry,
      () {},
      () => transport.invalidate(),
      elapsed: () => elapsed,
    );
    await policy.load();
    policy.activate(cert.bundle);
    endpoint = await free();
    qr = QrPairing(policy, elapsed: () => elapsed);
    transport = PeerTransport(endpoint, cert, qr, () {});
    await transport.listen();
  }

  Future<void> close() async {
    qr.cancel();
    policy.deactivate();
    await transport.close();
    await policy.drain();
    cert.dispose();
    await db.close();
  }

  Future<void> restart() async {
    await close();
    await open();
  }

  void approve() => policy.approve(policy.attempt!, comparedAllDigits: true);
  Future<void> confirm() => policy.confirm(policy.attempt!, transport);
  Future<PairAction?> ping(PeerLab other) =>
      transport.send(other.endpoint, policy.trustedPin(other.id)!);
}
