import 'dart:convert';

import '../../filename.dart';

enum InvalidSearch implements Exception { message }

void _require(bool condition) {
  if (!condition) throw InvalidSearch.message;
}

final _handle = RegExp(r'^[a-f0-9]{32}$');
final _unsafe = RegExp(r'[\x00-\x1f\x7f/\\:\u202a-\u202e\u2066-\u2069]');

bool _valid(String value, int bytes) =>
    value.length <= 512 &&
    !value.contains('\x00') &&
    !value.runes.any((r) => r >= 0xd800 && r <= 0xdfff) &&
    utf8.encode(value).length <= bytes;

// Only fixed arrays and scalar leaves. Bound depth before jsonDecode and
// require the canonical encoding to rule out coercions and extra fields.
T _parse<T>(String body, int budget, T Function(List<dynamic>) decode) {
  try {
    _require(body.length <= budget && utf8.encode(body).length <= budget);
    var depth = 0, quoted = false;
    for (var i = 0; i < body.length; i++) {
      final c = body[i];
      if (quoted && c == '\\') {
        i++;
      } else if (c == '"') {
        quoted = !quoted;
      } else if (!quoted) {
        if (c == '[') _require(++depth <= 3);
        if (c == ']') _require(--depth >= 0);
        _require(c != '{' && c != '}');
      }
    }
    final list = jsonDecode(body) as List;
    _require(jsonEncode(list) == body);
    return decode(list);
  } catch (_) {
    throw InvalidSearch.message;
  }
}

final class SearchRequest {
  SearchRequest(
    this.text, {
    this.extension,
    this.limit = maxRows,
    this.cursor,
    this.imageText = false,
  }) {
    _require(
      _valid(text, 1536) &&
          text.trim().isNotEmpty &&
          (extension == null ||
              (_valid(extension!, 128) &&
                  !normalizeExtension(extension)!.contains('.'))) &&
          limit >= 1 &&
          limit <= maxRows &&
          (cursor == null || _handle.hasMatch(cursor!)) &&
          utf8.encode(encode()).length <= maxBytes,
    );
  }
  static const maxBytes = 4096, maxRows = 20;
  final String text;
  final String? extension, cursor;
  final int limit;
  final bool imageText;
  String encode() =>
      jsonEncode([text, extension, limit, cursor, if (imageText) 'ocr1']);

  static SearchRequest parse(String body) => _parse(body, maxBytes, (a) {
    _require(a.length == 4 || (a.length == 5 && a[4] == 'ocr1'));
    return SearchRequest(
      a[0],
      extension: a[1],
      limit: a[2],
      cursor: a[3],
      imageText: a.length == 5,
    );
  });
}

/// An optional retrieval reference is advisory. No local locator or root.
/// Classification and extension are deterministic and never peer-supplied.
final class SearchHit {
  SearchHit(
    this.id,
    this.name,
    this.size,
    this.modifiedMs,
    SearchRequest request, {
    this.reference,
    this.snippet,
  }) : extension = finalExtension(name),
       folded = foldName(name) {
    final term = foldName(request.text.trim());
    _require(
      _handle.hasMatch(id) &&
          (reference == null || _handle.hasMatch(reference!)) &&
          _valid(name, 1536) &&
          !_unsafe.hasMatch(name) &&
          !unsafeSnippet.hasMatch(name) &&
          name != '.' &&
          name != '..' &&
          (size == null || size! >= 0) &&
          (modifiedMs == null ||
              (modifiedMs! >= -8640000000000000 &&
                  modifiedMs! <= 8640000000000000)) &&
          (request.extension == null ||
              normalizeExtension(request.extension) == extension) &&
          (snippet == null
              ? folded.contains(term)
              : request.imageText &&
                    imageQuery(term) &&
                    !folded.contains(term) &&
                    _valid(snippet!, 640) &&
                    snippet!.runes.length <= 160 &&
                    !unsafeSnippet.hasMatch(snippet!) &&
                    foldName(snippet!).contains(term)),
    );
    match = snippet != null
        ? FilenameMatch.imageText
        : folded == term
        ? FilenameMatch.exact
        : folded.startsWith(term)
        ? FilenameMatch.prefix
        : FilenameMatch.substring;
  }
  final String id, name, extension, folded;
  final String? reference, snippet;
  final int? size, modifiedMs;
  late final FilenameMatch match;

  List<Object?> toJson() => [
    id,
    name,
    size,
    modifiedMs,
    if (reference != null || snippet != null) reference,
    if (snippet != null) snippet,
  ];

  int compare(SearchHit other) {
    final band = match.index.compareTo(other.match.index);
    if (band != 0) return band;
    final key = compareFolded(folded, other.folded);
    return key == 0 ? id.compareTo(other.id) : key;
  }
}

final class SearchReply {
  const SearchReply(this.hits, this.next) : available = true;
  const SearchReply.unavailable()
    : hits = const [],
      next = null,
      available = false;
  static const maxBytes = 6144;
  final List<SearchHit> hits;
  final String? next;
  final bool available;

  String encode() => available ? jsonEncode([hits, next]) : '["not_available"]';

  static SearchReply parse(String body, SearchRequest request) =>
      _parse(body, maxBytes, (a) {
        if (a.length == 1 && a.first == 'not_available') {
          return const SearchReply.unavailable();
        }
        _require(a.length == 2);
        final rows = a.first as List;
        final cursor = a.last as String?;
        _require(
          rows.length <= request.limit &&
              (cursor == null ||
                  (_handle.hasMatch(cursor) &&
                      cursor != request.cursor &&
                      rows.isNotEmpty)),
        );
        final seen = <String>{}, hits = <SearchHit>[];
        for (final row in rows) {
          _require(
            row is List &&
                (row.length == 4 ||
                    (row.length == 5 && row[4] is String) ||
                    (row.length == 6 && row[5] is String)),
          );
          final hit = SearchHit(
            row[0],
            row[1],
            row[2],
            row[3],
            request,
            reference: row.length >= 5 ? row[4] : null,
            snippet: row.length == 6 ? row[5] : null,
          );
          _require(
            seen.add(hit.id) && (hits.isEmpty || hits.last.compare(hit) < 0),
          );
          hits.add(hit);
        }
        return SearchReply(List.unmodifiable(hits), cursor);
      });
}
