import '../../../core/database/database_service.dart';
import '../domain/indexed_file.dart';

final class IndexedFileRepository {
  const IndexedFileRepository(this._database);

  final DatabaseService _database;

  static const _insertSql = '''
    INSERT INTO files (
      root_id, name, extension, locator, relative_path, size_bytes, modified_at,
      indexed_at, mime_type
    )
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
  ''';

  static const _upsertSql =
      '''
    $_insertSql
    ON CONFLICT (root_id, locator) DO UPDATE SET
      name = excluded.name,
      extension = excluded.extension,
      relative_path = excluded.relative_path,
      size_bytes = excluded.size_bytes,
      modified_at = excluded.modified_at,
      indexed_at = excluded.indexed_at,
      mime_type = excluded.mime_type, object_evidence = NULL
  ''';

  Future<IndexedFile> insert(
    String rootId,
    IndexedFileMetadata metadata,
  ) async {
    final rows = await _database.select('$_insertSql RETURNING *', [
      rootId,
      ..._metadataValues(metadata),
    ]);
    return _readFile(rows.single);
  }

  /// Replaces metadata for a known ID within its existing root.
  Future<IndexedFile?> update(String id, IndexedFileMetadata metadata) async {
    final rows = await _database.select(
      '''
      UPDATE files
      SET name = ?, extension = ?, locator = ?, relative_path = ?, size_bytes = ?,
          modified_at = ?, indexed_at = ?, mime_type = ?, object_evidence = NULL
      WHERE id = ?
      RETURNING *
      ''',
      [..._metadataValues(metadata), id],
    );
    return rows.isEmpty ? null : _readFile(rows.single);
  }

  /// Keeps the existing ID when the root and exact locator match.
  Future<IndexedFile> upsert(
    String rootId,
    IndexedFileMetadata metadata,
  ) async {
    final rows = await _database.select('$_upsertSql RETURNING *', [
      rootId,
      ..._metadataValues(metadata),
    ]);
    return _readFile(rows.single);
  }

  /// Publishes the entire batch together, up to 500 items for one root.
  Future<void> upsertBatch(
    String rootId,
    Iterable<IndexedFileMetadata> files,
  ) => _database.executeBatch(
    _upsertSql,
    files.map((metadata) => [rootId, ..._metadataValues(metadata)]),
  );

  Future<IndexedFile?> getById(String id) async {
    final rows = await _database.select('SELECT * FROM files WHERE id = ?', [
      id,
    ]);
    return rows.isEmpty ? null : _readFile(rows.single);
  }

  /// Pass the last ID from the previous page as [afterId].
  Future<List<IndexedFile>> listByRoot(
    String rootId, {
    String? afterId,
    int limit = 50,
  }) async {
    DatabaseService.validatePageLimit(limit);
    final rows = await _database.select(
      'SELECT * FROM files WHERE root_id = ? AND id > ? ORDER BY id LIMIT ?',
      [rootId, afterId ?? '', limit],
    );
    return rows.map(_readFile).toList(growable: false);
  }

  Future<int> count({String? rootId}) async {
    final rows = await (rootId == null
        ? _database.select('SELECT count(*) AS total FROM files')
        : _database.select(
            'SELECT count(*) AS total FROM files WHERE root_id = ?',
            [rootId],
          ));
    return rows.single['total'] as int;
  }

  /// Removes the index row only.
  Future<bool> delete(String id) async =>
      await _database.execute('DELETE FROM files WHERE id = ?', [id]) > 0;

  static List<Object?> _metadataValues(IndexedFileMetadata metadata) {
    final extension = metadata.extension.trim().toLowerCase();
    return [
      metadata.name,
      extension.startsWith('.') ? extension.substring(1) : extension,
      metadata.locator,
      metadata.relativePath,
      metadata.sizeBytes,
      metadata.modifiedAt?.millisecondsSinceEpoch,
      metadata.indexedAt.millisecondsSinceEpoch,
      metadata.mimeType,
    ];
  }

  static IndexedFile _readFile(DatabaseRow row) {
    final modifiedAt = row['modified_at'] as int?;
    return IndexedFile(
      id: row['id'] as String,
      rootId: row['root_id'] as String,
      metadata: IndexedFileMetadata(
        name: row['name'] as String,
        extension: row['extension'] as String,
        locator: row['locator'] as String,
        relativePath: row['relative_path'] as String?,
        sizeBytes: row['size_bytes'] as int?,
        modifiedAt: modifiedAt == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(modifiedAt, isUtc: true),
        indexedAt: DateTime.fromMillisecondsSinceEpoch(
          row['indexed_at'] as int,
          isUtc: true,
        ),
        mimeType: row['mime_type'] as String?,
      ),
    );
  }
}
