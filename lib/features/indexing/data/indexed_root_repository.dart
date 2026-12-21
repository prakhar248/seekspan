import '../../../core/database/database_service.dart';
import '../../../core/database/database_exception.dart';
import '../application/indexing_session.dart';
import '../domain/folder_summary.dart';
import '../domain/indexed_root.dart';

class IndexedRootRepository {
  const IndexedRootRepository(this._database);

  final DatabaseService _database;

  /// One bounded read per group of folders, never one lookup per search hit.
  /// Runs have random IDs and no time column. Their rowid tracks insertion order.
  Future<List<({IndexedRoot root, FolderSummary summary})>> summaries({
    String? afterId,
    String? onlyId,
  }) async {
    final rows = await _database.select(
      '''
      SELECT r.*,
        (SELECT count(*) FROM files WHERE root_id = r.id) AS published,
          r.platform = 'windows' AND EXISTS(
            SELECT 1 FROM files WHERE root_id = r.id AND object_evidence IS NULL
          ) AS missing_identity,
        (SELECT status FROM index_runs WHERE root_id = r.id
         ORDER BY rowid DESC LIMIT 1) AS latest
      FROM indexed_roots r WHERE ${onlyId == null ? 'r.id > ?' : 'r.id = ?'}
      ORDER BY r.id LIMIT 100
    ''',
      [onlyId ?? afterId ?? ''],
    );
    return rows
        .map((row) {
          final root = fromRow(row);
          final latest = row['latest'];
          final outcome = root.status == IndexedRootStatus.inaccessible
              ? IndexOutcome.unauthorized
              : latest == 'running'
              ? IndexOutcome.unresolved
              : IndexOutcome.values.asNameMap()[latest];
          return (
            root: root,
            summary: FolderSummary(
              root.id,
              root.displayName,
              row['published'] as int,
              root.lastIndexedAt,
              outcome,
              needsIdentityRefresh: row['missing_identity'] == 1,
            ),
          );
        })
        .toList(growable: false);
  }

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
    return fromRow(rows.single);
  }

  /// A single snapshot answers both ownership and same-tree protection.
  /// Two matches or a reused owner on a different tree are ambiguous.
  Future<IndexedRoot?> forClaim(String tree, String owner) async {
    final rows = await _database.select(
      """SELECT * FROM indexed_roots
         WHERE saf_owner = ? OR (platform = 'android' AND locator = ?)
         LIMIT 2""",
      [owner, tree],
    );
    if (rows.isEmpty) return null;
    final root = fromRow(rows.single);
    if (root.platform != IndexedPlatform.android || root.locator != tree) {
      throw StateError('Inconsistent folder ownership.');
    }
    return root;
  }

  Future<IndexedRoot?> getById(String id) async {
    final rows = await _database.select(
      'SELECT * FROM indexed_roots WHERE id = ?',
      [id],
    );
    return rows.isEmpty ? null : fromRow(rows.single);
  }

  /// Pass the last ID from the previous page as [afterId].
  Future<List<IndexedRoot>> list({String? afterId, int limit = 50}) async {
    DatabaseService.validatePageLimit(limit);
    final rows = await _database.select(
      'SELECT * FROM indexed_roots WHERE id > ? ORDER BY id LIMIT ?',
      [afterId ?? '', limit],
    );
    return rows.map(fromRow).toList(growable: false);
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
    return rows.isEmpty ? null : fromRow(rows.single);
  }

  /// Removes the root and cascades to its file metadata in SQLite.
  Future<bool> remove(String id) async =>
      await _database.execute('DELETE FROM indexed_roots WHERE id = ?', [id]) >
      0;

  static IndexedRoot fromRow(DatabaseRow row) {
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
