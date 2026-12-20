import '../../../core/database/database_exception.dart';
import '../../../core/database/database_service.dart';
import '../../indexing/domain/indexed_root.dart';
import '../../sharing/application/sharing_service.dart';
import '../domain/search_page.dart';

/// All SQLite work uses the existing serialized database worker.
final class LocalSearchRepository {
  const LocalSearchRepository(this.database);
  final DatabaseService database;
  static const maxTextLength = 512;

  Future<SearchPage> search(
    String text, {
    String? extension,
    String? rootId,
    int limit = 50,
    SearchCursor? after,
    int requestId = 0,
  }) => _search(text, extension, rootId, limit, after, requestId, null);

  /// Internal first page only. No peer cursor or unscoped fallback. Results
  /// remain local and require final validation before any future submission.
  Future<List<LocalSearchResult>> searchScoped(
    AccessDecision decision,
    String text, {
    String? extension,
    String? rootId,
    int limit = 50,
  }) async {
    if (decision is! Allowed ||
        decision.capability != Capability.searchMetadata ||
        !decision.belongsTo(database) ||
        decision.rootIds.isEmpty ||
        (rootId != null && !decision.rootIds.contains(rootId)) ||
        !await decision.revalidate() ||
        !decision.current) {
      return const [];
    }
    final page = await _search(
      text,
      extension,
      rootId,
      limit,
      null,
      0,
      decision,
    );
    return await decision.revalidate() && decision.current
        ? page.results
        : const [];
  }

  Future<SearchPage> _search(
    String text,
    String? extension,
    String? rootId,
    int limit,
    SearchCursor? after,
    int requestId,
    Allowed? access,
  ) async {
    DatabaseService.validatePageLimit(limit);
    _validateText(text);
    if (extension != null) _validateText(extension);
    if (rootId != null) _validateText(rootId);
    final term = text.trim().replaceAllMapped(
      RegExp('[A-Z]'),
      (m) => m[0]!.toLowerCase(),
    );
    var suffix = extension?.trim().toLowerCase();
    if (suffix != null && suffix.startsWith('.')) suffix = suffix.substring(1);
    if (suffix != null && suffix.contains('.')) throw _invalid;
    final scope = (text: term, extension: suffix, rootId: rootId);
    if (after != null && after.scope != scope) throw _invalid;
    if (term.isEmpty) return SearchPage(const [], null, requestId);

    // Exact names sort before any longer prefix in SQLite BINARY order.
    final upper = _prefixEnd(term);
    final bindings = <Object?>[term];
    String bind(Object? value) {
      bindings.add(value);
      return '?${bindings.length}';
    }

    final prefixEnd = upper == null ? '' : 'AND folded < ${bind(upper)}';
    final filters = [
      if (access != null)
        '''AND root_id IN (
          SELECT g.root_id FROM peer_root_grants g
          JOIN peer_trust t ON t.device_id=g.device_id
          JOIN indexed_roots r ON r.id=g.root_id
          CROSS JOIN sharing_state s
          WHERE t.device_id=${bind(access.deviceId)}
            AND t.local_attempt=${bind(access.relationship)} AND t.revoked_at IS NULL
            AND g.search_metadata=1 AND s.revision=${bind(access.revision)}
            AND r.status='indexed' AND r.last_indexed_at IS NOT NULL
            AND g.root_id IN (${access.rootIds.map(bind).join(',')})
        )''',
      if (rootId != null) 'AND root_id = ${bind(rootId)}',
      if (suffix != null) 'AND extension = ${bind(suffix)}',
    ].join(' ');
    final key = after == null
        ? ''
        : 'AND (folded,id) > (${bind(after.foldedName)},${bind(after.fileId)})';
    final continuingSubstring = after?.match == FilenameMatch.substring;
    final n = bind(limit + 1);

    // Bound each ordered stream before sorting the combined page. The inner
    // projection fits in the search index, including both optional filters.
    final rows = await database.select('''
      WITH prefixes AS (
        SELECT id, folded, 0 AS band FROM files
        WHERE folded >= ?1 $prefixEnd $filters
          ${continuingSubstring ? 'AND 0' : key}
        ORDER BY folded, id LIMIT $n
      ), substrings AS (
        SELECT id, folded, 1 AS band FROM files
        WHERE instr(folded, ?1) > 1 $filters
          ${continuingSubstring ? key : ''}
        ORDER BY folded, id LIMIT ($n - (SELECT count(*) FROM prefixes))
      ), page AS MATERIALIZED (
        SELECT * FROM prefixes UNION ALL SELECT * FROM substrings
        ORDER BY band, folded, id LIMIT $n
      )
      SELECT f.id,f.root_id,f.name,f.extension,f.size_bytes,f.modified_at,
        r.status,p.folded,p.band FROM page p JOIN files f ON f.id=p.id
        JOIN indexed_roots r ON r.id=f.root_id
      ORDER BY p.band,p.folded,p.id
    ''', bindings);

    final hits = <LocalSearchResult>[];
    for (final row in rows.take(limit)) {
      final ms = row['modified_at'] as int?;
      hits.add(
        LocalSearchResult(
          fileId: row['id'] as String,
          rootId: row['root_id'] as String,
          name: row['name'] as String,
          extension: row['extension'] as String,
          sizeBytes: row['size_bytes'] as int?,
          modifiedAt: ms == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
          rootStatus: IndexedRootStatus.values.byName(row['status'] as String),
          match: row['band'] == 1
              ? FilenameMatch.substring
              : row['folded'] == term
              ? FilenameMatch.exact
              : FilenameMatch.prefix,
        ),
      );
    }
    final next = rows.length > limit
        ? SearchCursor(
            scope,
            hits.last.match,
            rows[limit - 1]['folded'] as String,
            hits.last.fileId,
          )
        : null;
    return SearchPage(List.unmodifiable(hits), next, requestId);
  }
}

const _invalid = DatabaseException(
  DatabaseError.invalidInput,
  'Invalid filename search parameters.',
);

void _validateText(String value) {
  if (value.length > LocalSearchRepository.maxTextLength ||
      value.contains('\u0000') ||
      value.runes.any((r) => r >= 0xd800 && r <= 0xdfff)) {
    throw _invalid;
  }
}

// First string after every UTF-8 BINARY key with this prefix. Carry over
// trailing maximum scalars and skip the UTF-16 surrogate interval.
String? _prefixEnd(String prefix) {
  final chars = prefix.runes.toList();
  while (chars.isNotEmpty && chars.last == 0x10ffff) {
    chars.removeLast();
  }
  if (chars.isEmpty) return null;
  chars.last = chars.last == 0xd7ff ? 0xe000 : chars.last + 1;
  return String.fromCharCodes(chars);
}
