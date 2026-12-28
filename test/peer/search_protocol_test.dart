import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/networking/protocol/diagnostic_http.dart';
import 'package:seekspan/core/networking/protocol/search_message.dart';

void main() {
  final req = SearchRequest('🚀%_', extension: '.TXT', limit: 2);
  final id = requestId(), file = 'a' * 32;
  final wire = DiagnosticHttp.searchRequest(id, req);
  test(
    'image response requires explicit opt-in and bounded matching plaintext',
    () {
      final request = SearchRequest('exam', imageText: true);
      expect(SearchRequest.parse(request.encode()).imageText, isTrue);
      expect(
        SearchRequest.parse(SearchRequest('exam').encode()).imageText,
        isFalse,
      );
      for (final snippet in [
        'no match',
        'exam\u202E',
        'exam\nbody',
        'exam${'x' * 157}',
      ]) {
        expect(
          () => SearchHit(file, 'a.jpg', 1, 2, request, snippet: snippet),
          throwsA(InvalidSearch.message),
        );
      }
      final encoded = SearchReply([
        SearchHit(file, 'a.jpg', 1, 2, request, snippet: 'My Exam'),
      ], null).encode();
      expect(
        () => SearchReply.parse(encoded, SearchRequest('exam')),
        throwsA(InvalidSearch.message),
      );
      expect(
        SearchReply.parse(encoded, request).hits.single.snippet,
        'My Exam',
      );
    },
  );
  final hit = SearchHit(file, '🚀%_.txt', null, null, req);
  final frame = DiagnosticHttp.request(production: true)..add(wire);
  final reply = frame.searchReply(SearchReply([hit], null));
  DiagnosticHttp client() =>
      DiagnosticHttp.response(id, production: true, expectedSearch: req);

  test('strict UTF-8 framing at every byte split', () {
    for (final bytes in [wire, reply]) {
      for (var i = 0; i < bytes.length; i++) {
        final parser = bytes == wire
            ? DiagnosticHttp.request(production: true)
            : client();
        expect(parser.add(bytes.sublist(0, i)), isFalse);
        expect(parser.add(bytes.sublist(i)), isTrue);
        if (bytes == wire) {
          expect(parser.search!.encode(), req.encode());
        } else {
          expect(parser.result!.hits.single.name, hit.name);
        }
      }
    }
  });

  test('route isolation, correlation and version', () {
    expect(
      () => DiagnosticHttp.request().add(wire),
      throwsA(ProtocolFailure.invalid),
    );
    expect(
      () => DiagnosticHttp.response(id, production: true).add(reply),
      throwsA(isA<ProtocolFailure>()),
    );
    expect(
      () => DiagnosticHttp.response(
        requestId(),
        production: true,
        expectedSearch: req,
      ).add(reply),
      throwsA(ProtocolFailure.invalid),
    );
    expect(
      () =>
          DiagnosticHttp.request(production: true)
              .add(utf8.encode(utf8.decode(wire).replaceFirst('/v1/', '/v2/'))),
      throwsA(ProtocolFailure.version),
    );
    expect(
      () => client().add(Uint8List.fromList([...reply, 0])),
      throwsA(ProtocolFailure.invalid),
    );
  });

  test('bounds enforced before reading body and on invalid UTF-8', () {
    Uint8List oversized(Uint8List bytes, int length) => utf8.encode(
      utf8
          .decode(bytes)
          .replaceFirst(
            RegExp(r'Content-Length: \d+'),
            'Content-Length: $length',
          ),
    );
    expect(
      () => client().add(oversized(reply, 6145)),
      throwsA(ProtocolFailure.limit),
    );
    expect(
      () => DiagnosticHttp.request(production: true).add(oversized(wire, 4097)),
      throwsA(ProtocolFailure.limit),
    );
    final corrupt = Uint8List.fromList(reply)..[reply.length - 4] = 255;
    expect(() => client().add(corrupt), throwsA(ProtocolFailure.invalid));
    expect(() => client().add(Uint8List(1024)), throwsA(ProtocolFailure.limit));
  });
  for (final (i, bad) in [
    'not JSON',
    '["x",null,0,null]',
    '["x",null,21,null]',
    '["x","a.b",1,null]',
    '["x",null,1,"bad"]',
    '{"peer":"x"}',
    '["x",null,1,null,"peer","root"]',
    '["x",null,1.0,null]',
    '[" ",null,1,null]',
    '[' * 2000 + ']' * 2000,
    jsonEncode(['x', '星' * 50, 1, null]),
    jsonEncode(['a' * 513, null, 1, null]),
    r'["\ud800",null,1,null]',
  ].indexed) {
    test(
      'invalid request $i',
      () => expect(
        () => SearchRequest.parse(bad),
        throwsA(InvalidSearch.message),
      ),
    );
  }
  for (final (i, bad) in [
    [[], file],
    [[], null, 0],
    ['not_available', 'reason'],
    [
      [hit, hit],
      null,
    ],
    [
      [hit, hit, hit],
      null,
    ],
    for (final field in [
      ['path', hit.name, 0, 0],
      [file, 'wrong.txt', 1, 2],
      [file, '🚀%_.jpg', 1, 2],
      [file, hit.name, -1, 2],
      [file, hit.name, 1, 8640000000000001],
      [file, hit.name, 1.0, null],
      [file, 'content://🚀%_.txt', 1, null],
      [file, 'C:\\🚀%_.txt', 1, null],
      [file, '🚀%_\u202e.txt', 1, null],
      [file, hit.name, 1, null, 'root'],
      [file, '🚀%_${'x' * 513}.txt', 1, null],
    ])
      [
        [field],
        null,
      ],
  ].indexed) {
    test(
      'invalid response $i',
      () => expect(
        () => SearchReply.parse(jsonEncode(bad), req),
        throwsA(InvalidSearch.message),
      ),
    );
  }
}
