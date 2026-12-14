import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
// Pointy Castle 4 has no barrel export for its fixed-work MAC comparison.
// ignore: implementation_imports
import 'package:pointycastle/src/utils.dart' show constantTimeAreEqual;

import '../../security/identity/identity.dart';
import '../endpoint.dart';
import '../public_exchange.dart';
import 'diagnostic_http.dart';
import 'qr_fields.dart';

enum QrFailure implements Exception {
  invalid,
  version,
  scope,
  expired,
  identity,
  unavailable,
  exhausted,
  duplicate,
}

/// Holds the optical secret only until the authenticated claim or termination.
/// No input, token or proof is included in errors or string representations.
final class QrInvitation {
  QrInvitation._(
    this.name,
    this.endpoint,
    this.id,
    this.leaf,
    this.session,
    this.expires,
    this._key,
  );
  static const lifetime = Duration(minutes: 5);
  static const port = 47281;
  static const maxBytes = 400;
  static final _hash = RegExp(r'^[0-9a-f]{64}$');
  final String name, id, leaf, session;
  final LanEndpoint endpoint;
  final DateTime expires;
  Uint8List? _key;

  factory QrInvitation.create(
    String label,
    LanEndpoint endpoint,
    PublicBundle host,
    DateTime now,
  ) {
    final random = Random.secure();
    return QrInvitation._(
      deviceLabel(label, 'Windows'),
      endpoint,
      host.id,
      host.certificateId,
      requestId(),
      now.toUtc().add(lifetime),
      Uint8List.fromList(List.generate(32, (_) => random.nextInt(256))),
    );
  }

  List<Object> get _public => [
    'seekspan-pair',
    1,
    encodeLabel(name),
    '${endpoint.address.address}:${endpoint.port}',
    id,
    leaf,
    session,
    expires.millisecondsSinceEpoch,
  ];

  String encode() => jsonEncode([..._public, qrBase64(_activeKey)]);

  static QrInvitation decode(String raw, LanEndpoint local, DateTime now) {
    try {
      if (raw.length > maxBytes || !PublicBundle.asciiIsPrintable(raw)) {
        throw QrFailure.invalid;
      }
      final f = jsonDecode(raw) as List;
      if (f.length != 9 || f[0] != 'seekspan-pair' || f[1] is! int) {
        throw QrFailure.invalid;
      }
      if (f[1] != 1) throw QrFailure.version;
      final endpoint = LanEndpoint.parse(f[3] as String);
      if (endpoint.port != port || !local.permits(endpoint.address)) {
        throw QrFailure.scope;
      }
      if (!_hash.hasMatch(f[4] as String) ||
          !_hash.hasMatch(f[5] as String) ||
          !DiagnosticHttp.uuid.hasMatch(f[6] as String)) {
        throw QrFailure.invalid;
      }
      final expires = DateTime.fromMillisecondsSinceEpoch(
        f[7] as int,
        isUtc: true,
      );
      final left = expires.difference(now);
      if (left <= Duration.zero) throw QrFailure.expired;
      if (left > lifetime) throw QrFailure.invalid;
      final result = QrInvitation._(
        decodeLabel(f[2] as String),
        endpoint,
        f[4] as String,
        f[5] as String,
        f[6] as String,
        expires,
        qrBytes(f[8] as String),
      );
      if (result.encode() != raw) {
        result.destroy();
        throw QrFailure.invalid;
      }
      return result;
    } on QrFailure {
      rethrow;
    } catch (_) {
      throw QrFailure.invalid;
    }
  }

  void requireHost(PublicBundle host) {
    if (host.id != id || host.certificateId != leaf) throw QrFailure.identity;
  }

  Uint8List get _activeKey => _key ?? (throw QrFailure.invalid);

  Uint8List _proof(PublicOffer phone, PublicOffer windows, String name) {
    requireHost(windows.bundle);
    final mac = HMac(SHA256Digest(), 64)..init(KeyParameter(_activeKey));
    return mac.process(
      ascii.encode(
        jsonEncode([
          'claim',
          ..._public,
          phone.bundle.id,
          phone.bundle.certificateId,
          phone.attempt,
          windows.attempt,
          encodeLabel(name),
        ]),
      ),
    );
  }

  PairMessage claim(PublicOffer phone, PublicOffer windows, String name) =>
      PairMessage(
        PairAction.claim,
        phone.bundle.id,
        id,
        phone.attempt,
        windows.attempt,
        name: name,
        proof: qrBase64(_proof(phone, windows, name)),
      );

  bool verifies(PairMessage message, PublicOffer phone, PublicOffer windows) =>
      message.action == PairAction.claim &&
      message.from == phone.bundle.id &&
      message.to == id &&
      message.sender == phone.attempt &&
      message.receiver == windows.attempt &&
      message.name != null &&
      message.proof != null &&
      constantTimeAreEqual(
        _proof(phone, windows, message.name!),
        qrBytes(message.proof!),
      );

  void destroy() {
    _key?.fillRange(0, 32, 0);
    _key = null;
  }
}
