import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../../security/identity/identity.dart';
import 'qr_fields.dart';
import 'search_message.dart';
import 'retrieval.dart';

enum ProtocolFailure implements Exception { invalid, limit, version }

String requestId() {
  final random = Random.secure();
  final b = List.generate(16, (_) => random.nextInt(256));
  b[6] = (b[6] & 15) | 64;
  b[8] = (b[8] & 63) | 128;
  final hex = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return [
    hex.substring(0, 8),
    hex.substring(8, 12),
    hex.substring(12, 16),
    hex.substring(16, 20),
    hex.substring(20),
  ].join('-');
}

/// One strict HTTP/1.1 profile. No generic HTTP parser, proxy, redirects,
/// chunking, compression, pipelining, optional headers or connection reuse.
class DiagnosticHttp {
  DiagnosticHttp.request({this.production = false})
    : _expected = null,
      pair = false,
      expectedSearch = null;
  DiagnosticHttp.response(
    String id, {
    this.production = false,
    this.pair = false,
    this.expectedSearch,
  }) : _expected = id;
  final bool production;
  bool pair;
  final SearchRequest? expectedSearch;
  bool _search = false, _retrieve = false;
  FileRequest? retrieval;
  String get correlation => _id!;
  static Uint8List fileRequest(String id, FileRequest request) => _encode(
    'POST /v1/file/retrieve HTTP/1.1',
    id,
    request.encode(),
    client: true,
    production: true,
  );
  SearchRequest? search;
  SearchReply? result;
  PairMessage? message;

  static const maxHeaders = 1024;
  static const maxBody = 256;
  static const maxClaim = 384;
  int get _limit => !production
      ? maxBody
      : _expected == null
      ? (_bodyStart == null || _search ? SearchRequest.maxBytes : maxClaim)
      : expectedSearch != null
      ? SearchReply.maxBytes
      : maxBody;
  static const _ping = '{"type":"ping"}';
  static const _pong = '{"type":"pong"}';
  static final uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );
  static final _route = RegExp(
    r'^POST /v([1-9][0-9]{0,2})/(ping|pair|search|file/retrieve) HTTP/1\.1$',
  );

  final String? _expected;
  final _bytes = <int>[];
  String? _id;
  int? _bodyStart;
  int _length = 0;
  bool _unsupported = false;

  static Uint8List _encode(
    String first,
    String? id,
    String body, {
    bool client = false,
    bool production = false,
  }) => utf8.encode(
    [
      first,
      if (client)
        'Host: ${production ? PublicBundle.host : DiagnosticCertificate.host}',
      'Content-Type: application/json',
      if (id != null) 'Seekspan-Request-Id: $id',
      'Content-Length: ${utf8.encode(body).length}',
      'Connection: close',
      '',
      body,
    ].join('\r\n'),
  );

  static Uint8List ping(String id) =>
      _encode('POST /v1/ping HTTP/1.1', id, _ping, client: true);
  static Uint8List peerRequest(String id, PairMessage? message) => _encode(
    'POST /v1/${message == null ? 'ping' : 'pair'} HTTP/1.1',
    id,
    message?.encode() ?? _ping,
    client: true,
    production: true,
  );
  static Uint8List searchRequest(String id, SearchRequest request) => _encode(
    'POST /v1/search HTTP/1.1',
    id,
    request.encode(),
    client: true,
    production: true,
  );
  Uint8List searchReply(SearchReply reply) {
    final body = reply.encode();
    if (utf8.encode(body).length > SearchReply.maxBytes) {
      throw ProtocolFailure.limit;
    }
    return _encode('HTTP/1.1 200 OK', _id, body);
  }

  Uint8List reply(PairMessage? message) =>
      _encode('HTTP/1.1 200 OK', _id, message?.encode() ?? _pong);
  Uint8List pong() => _encode('HTTP/1.1 200 OK', _id, _pong);

  Uint8List error(ProtocolFailure e) {
    final (status, code) = switch (e) {
      ProtocolFailure.invalid => ('400 Bad Request', 'invalid_request'),
      ProtocolFailure.limit => ('413 Content Too Large', 'limit_exceeded'),
      ProtocolFailure.version => ('404 Not Found', 'unsupported_version'),
    };
    return _encode(
      'HTTP/1.1 $status',
      _id,
      jsonEncode({
        'error': {'code': code, 'retryable': false},
      }),
    );
  }

  bool add(Uint8List chunk) {
    if (_bytes.length + chunk.length > maxHeaders + _limit) {
      throw ProtocolFailure.limit;
    }
    final start = max(3, _bytes.length);
    _bytes.addAll(chunk);
    if (_bodyStart == null) {
      for (var i = start; i < _bytes.length; i++) {
        if (_bytes[i] == 10 &&
            _bytes[i - 1] == 13 &&
            _bytes[i - 2] == 10 &&
            _bytes[i - 3] == 13) {
          if (i + 1 > maxHeaders) throw ProtocolFailure.limit;
          _headers(_bytes.sublist(0, i - 3));
          _bodyStart = i + 1;
          break;
        }
      }
    }
    final offset = _bodyStart;
    if (offset == null) {
      if (_bytes.length >= maxHeaders) throw ProtocolFailure.limit;
      return false;
    }
    if (_bytes.length < offset + _length) return false;
    if (_bytes.length != offset + _length) throw ProtocolFailure.invalid;
    if (_unsupported) throw ProtocolFailure.version;
    // Exact JSON grammar rejects duplicate keys, type confusion and extras.
    if (_search || expectedSearch != null) {
      try {
        if (!production || pair || _bytes[offset] != 91) {
          throw ProtocolFailure.invalid;
        }
        final body = utf8.decoder.convert(_bytes, offset);
        if (_search) {
          search = SearchRequest.parse(body);
        } else {
          result = SearchReply.parse(body, expectedSearch!);
        }
        return true;
      } catch (_) {
        throw ProtocolFailure.invalid;
      }
    }
    final body = String.fromCharCodes(_bytes, offset);
    if (_retrieve) {
      try {
        retrieval = FileRequest.parse(body);
        return true;
      } catch (_) {
        throw ProtocolFailure.invalid;
      }
    }
    if (pair) {
      message = PairMessage.parse(body, reply: _expected != null);
      return true;
    }
    if (body != (_expected == null ? _ping : _pong)) {
      throw ProtocolFailure.invalid;
    }
    return true;
  }

  void _headers(List<int> bytes) {
    final lines = String.fromCharCodes(bytes).split('\r\n');
    final first = lines.removeAt(0);
    if (_expected == null) {
      final route = _route.firstMatch(first);
      if (route == null ||
          lines.isEmpty ||
          lines.removeAt(0) !=
              'Host: ${production ? PublicBundle.host : DiagnosticCertificate.host}') {
        throw ProtocolFailure.invalid;
      }
      pair = route[2] == 'pair';
      _search = route[2] == 'search';
      _retrieve = route[2] == 'file/retrieve';
      if ((pair || _search || _retrieve) && !production) {
        throw ProtocolFailure.invalid;
      }
      _unsupported = route[1] != '1';
    } else if (first != 'HTTP/1.1 200 OK') {
      throw ProtocolFailure.invalid;
    }
    const prefix = 'Seekspan-Request-Id: ';
    const length = 'Content-Length: ';
    if (lines.length != 4 ||
        lines[0] != 'Content-Type: application/json' ||
        !lines[1].startsWith(prefix) ||
        !lines[2].startsWith(length) ||
        lines[3] != 'Connection: close') {
      throw ProtocolFailure.invalid;
    }
    final id = lines[1].substring(prefix.length);
    if (!uuid.hasMatch(id) || (_expected != null && _expected != id)) {
      throw ProtocolFailure.invalid;
    }
    _id = id;
    final count = lines[2].substring(length.length);
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(count)) {
      throw ProtocolFailure.invalid;
    }
    final cap = _search || expectedSearch != null
        ? _limit
        : pair && _expected == null
        ? maxClaim
        : maxBody;
    if (count.length > 4 || int.parse(count) > cap) {
      throw ProtocolFailure.limit;
    }
    _length = int.parse(count);
    if (_retrieve && _length != 71) throw ProtocolFailure.invalid;
  }
}

enum PairAction {
  confirm,
  reject,
  committed,
  rejected,
  pending,
  claim,
  claimed,
}

/// The orientation stays fixed in the response, including both attempt IDs.
final class PairMessage {
  const PairMessage(
    this.action,
    this.from,
    this.to,
    this.sender,
    this.receiver, {
    this.proof,
    this.name,
  });
  final String? proof, name;
  final PairAction action;
  final String from, to, sender, receiver;
  String encode() => jsonEncode([
    action.name,
    from,
    to,
    sender,
    receiver,
    if (action == PairAction.claim) ...[proof!, encodeLabel(name!)],
  ]);
  PairMessage withAction(PairAction value) =>
      PairMessage(value, from, to, sender, receiver);

  static PairMessage parse(String body, {required bool reply}) {
    try {
      final fields = (jsonDecode(body) as List).cast<String>();
      final action = PairAction.values.byName(fields.first);
      final id = RegExp(r'^[0-9a-f]{64}$');
      if ((action == PairAction.confirm ||
                  action == PairAction.reject ||
                  action == PairAction.claim) ==
              reply ||
          !id.hasMatch(fields[1]) ||
          !id.hasMatch(fields[2]) ||
          fields[1] == fields[2] ||
          !DiagnosticHttp.uuid.hasMatch(fields[3]) ||
          !DiagnosticHttp.uuid.hasMatch(fields[4]) ||
          fields[3] == fields[4]) {
        throw ProtocolFailure.invalid;
      }
      final claim = action == PairAction.claim;
      if (claim) qrBytes(fields[5]);
      final message = PairMessage(
        action,
        fields[1],
        fields[2],
        fields[3],
        fields[4],
        proof: claim ? fields[5] : null,
        name: claim ? decodeLabel(fields[6]) : null,
      );
      if (message.encode() != body) throw ProtocolFailure.invalid;
      return message;
    } catch (_) {
      throw ProtocolFailure.invalid;
    }
  }
}
