import '../../../core/database/database_service.dart';
import '../../../core/database/database_exception.dart';
import '../domain/indexed_root.dart';

final class IndexedRootRepository {
  const IndexedRootRepository(this._database);

  final DatabaseService _database;

  Future<IndexedRoot> create({
    required String displayName,
    required String locator,
    required IndexedPlatform platform,
    required DateTime createdAt,
    String? safOwner,
    IndexedRootStatus status = IndexedRootStatus.pending,
  }) async {
    // Binding an ownerless v1 registration and inserting a new one use the
    // same statement, so even a failed response cannot leave a partial update.
    final bindLegacy = platform == IndexedPlatform.android && safOwner != null
        ? 'ON CONFLICT(platform,locator) DO UPDATE SET saf_owner=excluded.saf_owner WHERE indexed_roots.saf_owner IS NULL'
        : '';
    final rows = await _database.select(
      '''
      INSERT INTO indexed_roots (display_name, locator, platform, created_at, status, saf_owner)
      VALUES (?, ?, ?, ?, ?, ?)
      $bindLegacy
      RETURNING *
      ''',
      [
        displayName,
        locator,
        platform.name,
        createdAt.millisecondsSinceEpoch,
        status.name,
        safOwner,
      ],
    );
    if (rows.isEmpty) {
      throw const DatabaseException(
        DatabaseError.constraintViolation,
        'The root is already registered.',
      );
    }
    return _readRoot(rows.single);
  }

  Future<IndexedRoot?> getById(String id) async {
    final rows = await _database.select(
      'SELECT * FROM indexed_roots WHERE id = ?',
      [id],
    );
    return rows.isEmpty ? null : _readRoot(rows.single);
  }

  /// Pass the last ID from the previous page as [afterId].
  Future<List<IndexedRoot>> list({String? afterId, int limit = 50}) async {
    DatabaseService.validatePageLimit(limit);
    final rows = await _database.select(
      'SELECT * FROM indexed_roots WHERE id > ? ORDER BY id LIMIT ?',
      [afterId ?? '', limit],
    );
    return rows.map(_readRoot).toList(growable: false);
  }

  /// Updates editable metadata. Passing null clears the last successful scan
  /// time. The root ID, platform, locator and creation time are immutable.
  Future<IndexedRoot?> update({
    required String id,
    required String displayName,
    required IndexedRootStatus status,
    required DateTime? lastIndexedAt,
  }) async {
    final rows = await _database.select(
      '''
      UPDATE indexed_roots
      SET display_name = ?, status = ?, last_indexed_at = ?
      WHERE id = ?
      RETURNING *
      ''',
      [displayName, status.name, lastIndexedAt?.millisecondsSinceEpoch, id],
    );
    return rows.isEmpty ? null : _readRoot(rows.single);
  }

  /// Removes the root and cascades to its file metadata in SQLite.
  Future<bool> remove(String id) async =>
      await _database.execute('DELETE FROM indexed_roots WHERE id = ?', [id]) >
      0;

  static IndexedRoot _readRoot(DatabaseRow row) {
    final lastIndexedAt = row['last_indexed_at'] as int?;
    return IndexedRoot(
      id: row['id'] as String,
      displayName: row['display_name'] as String,
      locator: row['locator'] as String,
      safOwner: row['saf_owner'] as String?,
      platform: IndexedPlatform.values.byName(row['platform'] as String),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row['created_at'] as int,
        isUtc: true,
      ),
      lastIndexedAt: lastIndexedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(lastIndexedAt, isUtc: true),
      status: IndexedRootStatus.values.byName(row['status'] as String),
    );
  }
}
