import '../../../core/database/database_service.dart';
import '../../devices/data/peer_registry.dart';
import '../../indexing/data/indexed_root_repository.dart';
import '../../indexing/domain/indexed_root.dart';

/// Both extra permissions depend on search. Neither implies the other.
enum Grant {
  none,
  search,
  searchAndRetrieve,
  searchImages,
  searchImagesAndRetrieve;

  bool get downloads =>
      this == searchAndRetrieve || this == searchImagesAndRetrieve;
  bool get images => this == searchImages || this == searchImagesAndRetrieve;

  static Grant permissions({required bool images, required bool downloads}) =>
      images
      ? (downloads ? searchImagesAndRetrieve : searchImages)
      : (downloads ? searchAndRetrieve : search);
}

typedef GrantRow = ({IndexedRoot root, Grant grant});
typedef GrantSnapshot = ({int revision, int count, List<GrantRow> rows});

/// Reads and single-statement transactions on the application's exclusive worker.
class SharingRepository {
  SharingRepository(this.database);
  final DatabaseService database;
  static const pageSize = 8;
  static const maxGrants = 32;

  // A public key may have been paired again. Match the exact relationship.
  static const _trust = '''
    p.device_id=? AND p.local_id=? AND p.local_attempt=? AND
    p.remote_attempt=? AND p.bundle=? AND p.revoked_at IS NULL
  ''';
  List<Object?> _bind(TrustedPeer peer) => [
    peer.id,
    peer.localId,
    peer.localAttempt,
    peer.remoteAttempt,
    peer.bundle.encode(),
  ];

  Future<int> revision(TrustedPeer peer) async =>
      (await database.select('''
      SELECT revision FROM peer_trust p CROSS JOIN sharing_state WHERE $_trust
    ''', _bind(peer))).single['revision']
          as int;

  /// The outer row distinguishes no folders from no current relationship.
  Future<GrantSnapshot> read(
    TrustedPeer peer, {
    int page = 0,
    bool grantedOnly = false,
    String? rootId,
  }) async {
    final limit = grantedOnly ? maxGrants : pageSize;
    final rows = await database.select(
      '''
      WITH folders AS (
        SELECT r.*,g.retrieve_file,g.image_text FROM indexed_roots r
        ${grantedOnly ? 'JOIN' : 'LEFT JOIN'} peer_root_grants g
          ON g.root_id=r.id AND g.device_id=? AND g.search_metadata=1
        ${rootId == null ? '' : 'WHERE r.id=?'}
        ORDER BY r.id LIMIT ? OFFSET ?
      )
      SELECT f.*,s.revision,
        (SELECT count(*) FROM peer_root_grants WHERE device_id=p.device_id) AS total
      FROM peer_trust p CROSS JOIN sharing_state s LEFT JOIN folders f ON 1
      WHERE $_trust ORDER BY f.id
    ''',
      [peer.id, ?rootId, limit + 1, page * limit, ..._bind(peer)],
    );
    return (
      revision: rows.first['revision'] as int,
      count: rows.first['total'] as int,
      rows: [
        for (final row in rows)
          if (row['id'] != null)
            (
              root: IndexedRootRepository.fromRow(row),
              grant: switch (row['retrieve_file']) {
                null => Grant.none,
                0 || 1 => Grant.permissions(
                  images: row['image_text'] == 1,
                  downloads: row['retrieve_file'] == 1,
                ),
                _ => throw StateError('Invalid grant'),
              },
            ),
      ],
    );
  }

  /// Null root is reserved for withdrawing all. Compare the editor's snapshot
  /// inside the write so a delayed confirmation cannot undo a withdrawal.
  Future<void> write(
    TrustedPeer peer,
    String? rootId,
    Grant grant,
    int revision,
  ) async {
    if (grant == Grant.none) {
      await database.execute(
        '''
        DELETE FROM peer_root_grants WHERE device_id=?
          ${rootId == null ? '' : 'AND root_id=?'}
          AND EXISTS(SELECT 1 FROM peer_trust p CROSS JOIN sharing_state s
            WHERE $_trust AND s.revision=?)
      ''',
        [peer.id, ?rootId, ..._bind(peer), revision],
      );
      return;
    }
    if (rootId == null) throw ArgumentError();
    final now = DateTime.now().millisecondsSinceEpoch;
    await database.execute(
      '''
      INSERT INTO peer_root_grants
        (device_id,root_id,search_metadata,retrieve_file,image_text,created_at,modified_at)
      SELECT p.device_id,r.id,1,?,?,?,? FROM peer_trust p
        CROSS JOIN sharing_state s JOIN indexed_roots r ON r.id=?
      WHERE $_trust AND s.revision=?
        AND (EXISTS(SELECT 1 FROM peer_root_grants WHERE device_id=p.device_id AND root_id=r.id)
          OR (SELECT count(*) FROM peer_root_grants WHERE device_id=p.device_id) < ?)
      ON CONFLICT(device_id,root_id) DO UPDATE
        SET retrieve_file=excluded.retrieve_file, image_text=excluded.image_text,
            modified_at=max(modified_at,excluded.modified_at)
    ''',
      [
        grant.downloads ? 1 : 0,
        grant.images ? 1 : 0,
        now,
        now,
        rootId,
        ..._bind(peer),
        revision,
        maxGrants,
      ],
    );
  }
}
