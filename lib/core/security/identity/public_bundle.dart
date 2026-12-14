part of 'identity.dart';

enum BundleFailure implements Exception { invalid, expired, self, changed }

/// A single canonical leaf profile. Rebuilding the entire DER envelope from
/// bounded fields also rejects extra extensions and ambiguous BER encodings.
final class PublicBundle {
  PublicBundle._(
    this.identity,
    this.issued,
    this.serial,
    this._signature,
    Uint8List bytes,
  ) : der = bytes.asUnmodifiableView(),
      certificateId = _hex(SHA256Digest().process(bytes));

  static const maxBytes = 1300;
  static const host = 'peer.seekspan.invalid';
  static const _name = 'Seekspan peer v1';
  static const _skew = Duration(minutes: 5);
  static const _validity = Duration(days: 730);
  final PublicIdentity identity;
  final DateTime issued;
  final BigInt serial;
  final ECSignature _signature;
  final Uint8List der;
  final String certificateId;
  String get id => identity.deviceId;
  DateTime get expires => issued.add(_validity);
  bool validAt(DateTime now) =>
      !now.isBefore(issued.subtract(_skew)) && now.isBefore(expires);

  // The redundant signature coordinates allow strict reconstruction before
  // passing any external certificate to the native X.509 parser.
  String encode() => jsonEncode({
    ...identity.toJson(),
    'protocol': 1,
    'issued': issued.millisecondsSinceEpoch ~/ 1000,
    'serial': serial.toRadixString(16),
    'r': _signature.r.toRadixString(16),
    's': _signature.s.toRadixString(16),
    'certificate': base64.encode(der),
    'certificateId': certificateId,
  });

  static Future<PublicBundle> import(String text, String localId) {
    if (text.length > maxBytes) return Future.error(BundleFailure.invalid);
    return Isolate.run(() {
      final bundle = _decodePublic(text);
      if (bundle.id == localId) throw BundleFailure.self;
      if (!bundle.validAt(DateTime.now())) throw BundleFailure.expired;
      return bundle;
    });
  }

  /// A stored expired certificate must still be visible for revocation.
  static Future<List<PublicBundle>> decodeStored(List<String> records) =>
      Isolate.run(() => records.map(_decodePublic).toList());

  static PublicBundle _decodePublic(String text) {
    try {
      if (text.length > maxBytes || !asciiIsPrintable(text)) {
        throw const FormatException();
      }
      final map = jsonDecode(text) as Map<String, dynamic>;
      final spki = base64.decode(map['spki'] as String);
      if (spki.length != 91) throw const FormatException();
      final point = spki.sublist(26);
      final identity = PublicIdentity.fromPoint(point);
      if (base64.encode(identity.spki) != map['spki'] ||
          identity.deviceId != map['deviceId']) {
        throw const FormatException();
      }
      // Pointy Castle's uncompressed decoder alone does not check the
      // curve equation. Decompress X and require the exact original X,Y.
      final q = _domain.curve.decodePoint([
        2 + (point.last & 1),
        ...point.sublist(1, 33),
      ])!;
      if (q.isInfinity || _hex(q.getEncoded(false)) != _hex(point)) {
        throw const FormatException();
      }
      final seconds = map['issued'] as int;
      if (seconds < 1577836800 || seconds > 4102444800) {
        throw const FormatException();
      }
      final issued = DateTime.fromMillisecondsSinceEpoch(
        seconds * 1000,
        isUtc: true,
      );
      BigInt integer(String field, int digits) {
        final hex = map[field] as String;
        if (hex.length > digits ||
            !RegExp(r'^[1-9a-f][0-9a-f]*$').hasMatch(hex)) {
          throw const FormatException();
        }
        return BigInt.parse(hex, radix: 16);
      }

      final serial = integer('serial', 33);
      final signature = ECSignature(integer('r', 64), integer('s', 64));
      if (signature.r >= _domain.n || signature.s >= _domain.n) {
        throw const FormatException();
      }
      final tbs = _leaf(
        point,
        serial,
        _name,
        host,
        issued.subtract(_skew),
        issued.add(_validity),
      );
      final bundle = PublicBundle._(
        identity,
        issued,
        serial,
        signature,
        _encodeLeaf(tbs, signature),
      );
      if (bundle.encode() != text) throw const FormatException();
      final verifier = Signer('SHA-256/ECDSA')
        ..init(false, PublicKeyParameter<ECPublicKey>(ECPublicKey(q, _domain)));
      if (!verifier.verifySignature(tbs.encode(), signature)) {
        throw const FormatException();
      }
      SecurityContext(withTrustedRoots: false)
          .setTrustedCertificatesBytes(pemBytes('CERTIFICATE', bundle.der));
      return bundle;
    } catch (_) {
      throw BundleFailure.invalid;
    }
  }

  static bool asciiIsPrintable(String s) =>
      s.codeUnits.every((c) => c >= 32 && c <= 126);
}

final class PeerCertificate {
  PeerCertificate._(this.bundle, this._key);
  final PublicBundle bundle;
  PublicIdentity get identity => bundle.identity;
  final Uint8List _key;
  bool _closed = false;
  static PeerCertificate _open(Uint8List bytes, String? saved, DateTime time) {
    final pair = _decode(bytes);
    final identity = PublicIdentity.fromPoint(pair.point);
    final PublicBundle bundle;
    if (saved == null) {
      final issued = DateTime.fromMillisecondsSinceEpoch(
        time.millisecondsSinceEpoch ~/ 1000 * 1000,
        isUtc: true,
      );
      final serial = _serial();
      final tbs = _leaf(
        pair.point,
        serial,
        PublicBundle._name,
        PublicBundle.host,
        issued.subtract(PublicBundle._skew),
        issued.add(PublicBundle._validity),
      );
      final sig = _sign(pair.key, tbs.encode());
      final generated = PublicBundle._(
        identity,
        issued,
        serial,
        sig,
        _encodeLeaf(tbs, sig),
      );
      bundle = PublicBundle._decodePublic(generated.encode());
    } else {
      bundle = PublicBundle._decodePublic(saved);
      if (bundle.id != identity.deviceId) throw IdentityFailure.invalid;
    }
    return PeerCertificate._(bundle, _privatePem(bytes, pair.point));
  }

  void install(SecurityContext context) {
    if (_closed) throw IdentityFailure.closed;
    context
      ..useCertificateChainBytes(pemBytes('CERTIFICATE', bundle.der))
      ..usePrivateKeyBytes(_key);
  }

  void dispose() {
    _closed = true;
    _key.fillRange(0, _key.length, 0);
  }
}
