import '../../../core/filename.dart';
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
  }) => _search(text, extension, rootId, limit, after, requestId, null, true);

  /// Empty scope never falls through to an owner query.
  Future<List<LocalSearchResult>> searchScoped(
    AccessDecision decision,
    String text, {
    String? extension,
    String? rootId,
    int limit = 50,
  }) async =>
      (await searchScopedPage(
        decision,
        text,
        extension: extension,
        rootId: rootId,
        limit: limit,
      ))?.results ??
      const [];

  /// Only a server-held keyset may be supplied here. Null means denial.
  Future<SearchPage?> searchScopedPage(
    AccessDecision decision,
    String text, {
    String? extension,
    String? rootId,
    int limit = 50,
    SearchCursor? after,
    bool imageText = false,
  }) async {
    if (decision is! Allowed ||
        decision.capability != Capability.searchMetadata ||
        !decision.belongsTo(database) ||
        decision.rootIds.isEmpty ||
        (rootId != null && !decision.rootIds.contains(rootId)) ||
        !await decision.revalidate() ||
        !decision.current) {
      return null;
    }
    final page = await _search(
      text,
      extension,
      rootId,
      limit,
      after,
      0,
      decision,
      imageText,
    );
    return await decision.revalidate() && decision.current ? page : null;
  }

  Future<SearchPage> _search(
    String text,
    String? extension,
    String? rootId,
    int limit,
    SearchCursor? after,
    int requestId,
    Allowed? access,
    bool imageText,
  ) async {
    DatabaseService.validatePageLimit(limit);
    _validateText(text);
    if (extension != null) _validateText(extension);
    if (rootId != null) _validateText(rootId);
    final term = foldName(text.trim());
    final suffix = normalizeExtension(extension);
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
    final continuingImages = after?.match == FilenameMatch.imageText;
    final n = bind(limit + 1);
    final includeText = imageText && imageQuery(term);
    // Quote the whole trigram phrase, then verify the exact literal under
    // the same ASCII fold as names. Never interpret FTS operators.
    final phrase = includeText ? bind('"${term.replaceAll('"', '""')}"') : null;
    final imageGrant = access == null
        ? ''
        : '''
      AND root_id IN (SELECT root_id FROM peer_root_grants
        WHERE device_id=${bind(access.deviceId)} AND image_text=1)
    ''';

    // Bound each ordered stream before sorting the combined page. The inner
    // projection fits in the search index, including both optional filters.
    // A grant subquery can otherwise make SQLite sort every matching row
    // from the root index. Keep the bounded ordered scans for peer pages.
    final source = access == null
        ? 'files'
        : 'files INDEXED BY files_by_search_name';
    final rows = await database.select('''
      WITH prefixes AS (
        SELECT id, folded, 0 AS band FROM $source
        WHERE folded >= ?1 $prefixEnd $filters
          ${continuingSubstring || continuingImages ? 'AND 0' : key}
        ORDER BY folded, id LIMIT $n
      ), substrings AS (
        SELECT id, folded, 1 AS band FROM $source
        WHERE instr(folded, ?1) > 1 $filters
          ${continuingImages
        ? 'AND 0'
        : continuingSubstring
        ? key
        : ''}
        ORDER BY folded, id LIMIT ($n - (SELECT count(*) FROM prefixes))
      ), images AS (
        SELECT id, folded, 2 AS band FROM ocr_fts
        CROSS JOIN ocr_items o ON o.ticket=ocr_fts.rowid CROSS JOIN files ON id=o.file_id
        WHERE ${includeText ? 'ocr_fts MATCH $phrase' : '0'} AND o.state='ready'
          AND instr(lower(o.body),?1)>0 AND instr(folded,?1)=0
          $filters $imageGrant ${continuingImages ? key : ''}
        ORDER BY folded,id LIMIT ($n - (SELECT count(*) FROM prefixes)
          - (SELECT count(*) FROM substrings))
      ), page AS MATERIALIZED (
        SELECT * FROM prefixes UNION ALL SELECT * FROM substrings UNION ALL SELECT * FROM images
        ORDER BY band, folded, id LIMIT $n
      )
      SELECT f.id,f.root_id,f.name,f.extension,f.size_bytes,f.modified_at,
        r.status,p.folded,p.band,
        CASE WHEN p.band=2 THEN (SELECT substr(body,max(1,instr(lower(body),?1)-36),160)
          FROM ocr_items WHERE file_id=p.id) END AS snippet,
        (r.platform='android' OR f.object_evidence IS NOT NULL) AS observed FROM page p JOIN files f ON f.id=p.id
        JOIN indexed_roots r ON r.id=f.root_id
      ORDER BY p.band,p.folded,p.id
    ''', bindings);

    final hits = <LocalSearchResult>[];
    for (final row in rows.take(limit)) {
      final ms = row['modified_at'] as int?;
      hits.add(
        LocalSearchResult(
          fileId: row['id'] as String,
          canRetrieve:
              row['observed'] == 1 &&
              row['size_bytes'] != null &&
              ms != null &&
              (access?.retrievalRoots.contains(row['root_id']) ?? false),
          rootId: row['root_id'] as String,
          name: row['name'] as String,
          extension: row['extension'] as String,
          sizeBytes: row['size_bytes'] as int?,
          modifiedAt: ms == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
          rootStatus: IndexedRootStatus.values.byName(row['status'] as String),
          snippet: row['snippet'] as String?,
          match: row['band'] == 2
              ? FilenameMatch.imageText
              : row['band'] == 1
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
