import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart';

import '../credentials/credential_store.dart';

part 'certificate.dart';
part 'public_bundle.dart';

enum IdentityFailure implements Exception { unavailable, invalid, closed }

class PublicIdentity {
  PublicIdentity._(this.spki) : deviceId = _hex(SHA256Digest().process(spki));
  final Uint8List spki;
  final String deviceId;

  /// Serializes an already validated P-256 public point (RFC 5480).
  factory PublicIdentity.fromPoint(Uint8List point) {
    if (point.length != 65 || point.first != 4) throw IdentityFailure.invalid;
    return PublicIdentity._(_spki(point).encode().asUnmodifiableView());
  }

  Map<String, Object> toJson() => {
    'version': 1,
    'spki': base64.encode(spki),
    'deviceId': deviceId,
  };
}

String _hex(List<int> data) =>
    data.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

final _domain = ECDomainParameters('prime256v1');

Uint8List _randomBytes(int length) {
  final random = Random.secure();
  return Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
}

Uint8List _generate() {
  final random = FortunaRandom()..seed(KeyParameter(_randomBytes(32)));
  final generator = ECKeyGenerator()
    ..init(ParametersWithRandom(ECKeyGeneratorParameters(_domain), random));
  final pair = generator.generateKeyPair();
  final point = pair.publicKey.Q!.getEncoded(false);
  // Convert the positive DER INTEGER to a fixed-width unsigned scalar.
  final integer = ASN1Integer(pair.privateKey.d!)..encode();
  final scalar = integer.valueBytes!;
  final length = min(32, scalar.length);
  return Uint8List(65)
    ..[0] = 1
    ..setRange(33 - length, 33, scalar, scalar.length - length)
    ..setRange(33, 65, SHA256Digest().process(point));
}

({ECPrivateKey key, Uint8List point}) _decode(Uint8List record) {
  if (record.length != 65 || record.first != 1) throw IdentityFailure.invalid;
  final d = ASN1Utils.osp2i(record.sublist(1, 33));
  if (d <= BigInt.zero || d >= _domain.n) throw IdentityFailure.invalid;
  final point = (_domain.G * d)!.getEncoded(false);
  if (_hex(SHA256Digest().process(point)) != _hex(record.sublist(33))) {
    throw IdentityFailure.invalid;
  }
  return (key: ECPrivateKey(d, _domain), point: point);
}

Future<T> _withKey<T>(
  CredentialStore store,
  T Function(Uint8List) use, {
  Future<bool> Function()? mayCreate,
}) async {
  Uint8List? raw;
  try {
    raw = await store.read();
    if (raw == null) {
      if (mayCreate != null && !await mayCreate()) {
        throw IdentityFailure.invalid;
      }
      final candidate = await Isolate.run(_generate);
      try {
        raw = await store.installIfAbsent(candidate);
        if (identical(raw, candidate)) raw = Uint8List.fromList(raw);
      } finally {
        candidate.fillRange(0, candidate.length, 0);
      }
    }
    final bytes = raw;
    return await Isolate.run(() => use(bytes));
  } on IdentityFailure {
    rethrow;
  } catch (_) {
    throw IdentityFailure.unavailable;
  } finally {
    raw?.fillRange(0, raw.length, 0);
  }
}

/// Lazy, application-scoped public view. No network or database side effects.
class DeviceIdentityService {
  DeviceIdentityService(this._store, {this.mayCreate});
  final Future<bool> Function()? mayCreate;
  final CredentialStore _store;
  Future<PublicIdentity>? _opening;
  bool _closed = false;

  Future<PublicIdentity> initialize() {
    if (_closed) return Future.error(IdentityFailure.closed);
    return _opening ??= _load();
  }

  Future<PublicIdentity> _load() async {
    try {
      return await _withKey(
        _store,
        (bytes) => PublicIdentity.fromPoint(_decode(bytes).point),
        mayCreate: mayCreate,
      );
    } catch (_) {
      _opening = null;
      rethrow;
    }
  }

  /// The private key is read only while enabling the network.
  Future<PeerCertificate> openCertificate({
    String? saved,
    DateTime? issued,
  }) async {
    final expected = await initialize();
    final result = await _withKey(
      _store,
      (bytes) =>
          PeerCertificate._open(bytes, saved, issued ?? DateTime.now().toUtc()),
      mayCreate: () async => false,
    );
    if (_closed || result.identity.deviceId != expected.deviceId) {
      result.dispose();
      throw IdentityFailure.invalid;
    }
    return result;
  }

  Future<void> close() async {
    _closed = true;
    try {
      await _opening;
    } on IdentityFailure {
      // The caller of initialize owns the failure.
    }
    _opening = null;
  }
}
