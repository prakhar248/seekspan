part of 'identity.dart';

ASN1Sequence _sequence(List<ASN1Object> parts) => ASN1Sequence(elements: parts);
ASN1ObjectIdentifier _oid(String value) =>
    ASN1ObjectIdentifier.fromIdentifierString(value);
ASN1Object _explicit(int number, ASN1Object value) =>
    ASN1Object(tag: 0xa0 + number)..valueBytes = value.encode();

ASN1Sequence _spki(Uint8List point) => _sequence([
  _sequence([_oid('1.2.840.10045.2.1'), _oid('1.2.840.10045.3.1.7')]),
  ASN1BitString(stringValues: point),
]);

Uint8List pemBytes(String type, Uint8List der) {
  final body = base64.encode(der);
  final lines = [
    for (int i = 0; i < body.length; i += 64)
      body.substring(i, min(i + 64, body.length)),
  ];
  return ascii.encode(
    '-----BEGIN $type-----\n${lines.join('\n')}\n-----END $type-----\n',
  );
}

/// Issuing a short-lived test certificate never changes the stored key.
class DiagnosticCertificate {
  DiagnosticCertificate._(this.identity, this.der, this._key);
  static const host = 'diagnostic.seekspan.invalid';
  final PublicIdentity identity;
  final Uint8List der;
  final Uint8List _key;
  bool _closed = false;

  static Future<DiagnosticCertificate> issue(SyntheticStore syntheticStore) =>
      _withKey(syntheticStore, _issue);

  void install(SecurityContext context) {
    if (_closed) throw IdentityFailure.closed;
    context
      ..useCertificateChainBytes(pemBytes('CERTIFICATE', der))
      ..usePrivateKeyBytes(_key);
  }

  void dispose() {
    _closed = true;
    _key.fillRange(0, _key.length, 0);
  }

  static DiagnosticCertificate _issue(Uint8List bytes) {
    final pair = _decode(bytes);
    final identity = PublicIdentity.fromPoint(pair.point);
    final now = DateTime.now().toUtc();
    final tbs = _leaf(
      pair.point,
      _serial(),
      'Seekspan diagnostic',
      host,
      now.subtract(const Duration(minutes: 5)),
      now.add(const Duration(hours: 24)),
    );
    final sig = _sign(pair.key, tbs.encode());
    return DiagnosticCertificate._(
      identity,
      _encodeLeaf(tbs, sig).asUnmodifiableView(),
      _privatePem(bytes, pair.point),
    );
  }
}

Uint8List _privatePem(Uint8List bytes, Uint8List point) {
  // RFC 5915 ECPrivateKey. Context tags identify parameters and public key.
  final privateKey = _sequence([
    ASN1Integer(BigInt.one),
    ASN1OctetString(octets: bytes.sublist(1, 33)),
    _explicit(0, _oid('1.2.840.10045.3.1.7')),
    _explicit(1, ASN1BitString(stringValues: point)),
  ]);
  return pemBytes('EC PRIVATE KEY', privateKey.encode());
}

BigInt _serial() => ASN1Utils.osp2i(_randomBytes(16)) + BigInt.one;
ASN1Sequence _signatureAlgorithm() => _sequence([_oid('1.2.840.10045.4.3.2')]);
ASN1Sequence _leaf(
  Uint8List point,
  BigInt serial,
  String commonName,
  String host,
  DateTime start,
  DateTime end,
) {
  final name = _sequence([
    ASN1Set(
      elements: [
        _sequence([
          _oid('2.5.4.3'),
          ASN1PrintableString(stringValue: commonName),
        ]),
      ],
    ),
  ]);

  ASN1Object time(DateTime t) =>
      t.year < 2050 ? ASN1UtcTime(t) : ASN1GeneralizedTime(t);
  ASN1Sequence extension(
    String id,
    ASN1Object value, {
    bool critical = false,
  }) => _sequence([
    _oid(id),
    if (critical) ASN1Boolean(true),
    ASN1OctetString(octets: value.encode()),
  ]);

  // RFC 5280 v3 leaf profile. No CA or certificate-signing authority.
  return _sequence([
    _explicit(0, ASN1Integer(BigInt.two)),
    ASN1Integer(serial),
    _signatureAlgorithm(),
    name,
    _sequence([time(start), time(end)]),
    name,
    _spki(point),
    _explicit(
      3,
      _sequence([
        extension('2.5.29.19', _sequence([]), critical: true),
        // See ADR 0007 for why the optional KeyUsage extension is absent.
        extension(
          '2.5.29.37',
          _sequence([_oid('1.3.6.1.5.5.7.3.1'), _oid('1.3.6.1.5.5.7.3.2')]),
        ),
        extension(
          '2.5.29.17',
          _sequence([ASN1IA5String(stringValue: host, tag: 0x82)]),
        ),
      ]),
    ),
  ]);
}

ECSignature _sign(ECPrivateKey key, Uint8List encoded) {
  final signer = Signer('SHA-256/DET-ECDSA')
    ..init(true, PrivateKeyParameter<ECPrivateKey>(key));
  return signer.generateSignature(encoded) as ECSignature;
}

Uint8List _encodeLeaf(ASN1Sequence tbs, ECSignature sig) {
  final encoded = _sequence([ASN1Integer(sig.r), ASN1Integer(sig.s)]).encode();
  return _sequence([
    tbs,
    _signatureAlgorithm(),
    ASN1BitString(stringValues: encoded),
  ]).encode();
}
