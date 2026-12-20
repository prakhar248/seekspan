import '../../../core/database/database_service.dart';
import '../../../core/networking/protocol/diagnostic_http.dart';
import '../../../core/security/identity/identity.dart';

final class TrustedPeer {
  TrustedPeer(
    this.bundle,
    this.localId,
    this.localAttempt,
    this.remoteAttempt,
    this.pairedAt,
  );
  final PublicBundle bundle;
  final String localId, localAttempt, remoteAttempt;
  final DateTime pairedAt;
  String get id => bundle.id;
  // Pairing labels are transient and untrusted. Keep the full key alongside.
  String get displayName => 'Device ${id.substring(0, 8)}';

  bool acknowledges(PairMessage msg, DateTime now) =>
      msg.action == PairAction.confirm &&
      msg.sender == remoteAttempt &&
      msg.receiver == localAttempt &&
      msg.to == localId &&
      msg.from == id &&
      !now.isBefore(pairedAt) &&
      now.difference(pairedAt) < const Duration(minutes: 5);
}

final class PeerRegistry {
  PeerRegistry(this._db);
  final DatabaseService _db;
  static const capacity = 16;
  bool get isOpen => _db.isOpen;
  Future<bool> mayCreateIdentity() async => (await _db.select(
    'SELECT 1 FROM local_certificate UNION ALL SELECT 1 FROM peer_trust LIMIT 1',
  )).isEmpty;

  Future<PeerCertificate> openLocal(
    DeviceIdentityService identity, {
    bool renew = false,
  }) async {
    final rows = await _db.select(
      'SELECT bundle FROM local_certificate WHERE singleton=1',
    );
    final saved = rows.firstOrNull?['bundle'] as String?;
    if (saved == null && !await mayCreateIdentity()) {
      throw IdentityFailure.invalid;
    }
    final cert = await identity.openCertificate(saved: saved);
    try {
      if (renew) {
        if (saved == null || DateTime.now().isBefore(cert.bundle.expires)) {
          throw BundleFailure.invalid;
        }
        final fresh = await identity.openCertificate();
        try {
          if (await _db.execute(
                'UPDATE local_certificate SET bundle=? WHERE singleton=1 AND bundle=? AND NOT EXISTS (SELECT 1 FROM peer_trust WHERE revoked_at IS NULL)',
                [fresh.bundle.encode(), saved],
              ) !=
              1) {
            throw BundleFailure.changed;
          }
          cert.dispose();
          return fresh;
        } catch (_) {
          fresh.dispose();
          rethrow;
        }
      }
      if (!cert.bundle.validAt(DateTime.now())) throw BundleFailure.expired;
      if (saved == null) {
        await _db.execute('INSERT INTO local_certificate VALUES(1,?)', [
          cert.bundle.encode(),
        ]);
      }
      return cert;
    } catch (_) {
      cert.dispose();
      rethrow;
    }
  }

  Future<List<TrustedPeer>> load() async {
    final rows = await _db.select(
      'SELECT * FROM peer_trust WHERE revoked_at IS NULL ORDER BY paired_at LIMIT ?',
      [capacity + 1],
    );
    if (rows.length > capacity) throw BundleFailure.invalid;
    if (rows.isEmpty) return [];
    final bundles = await PublicBundle.decodeStored([
      for (final row in rows) row['bundle'] as String,
    ]);
    return [for (final (i, row) in rows.indexed) _validate(bundles[i], row)];
  }

  TrustedPeer _validate(PublicBundle bundle, DatabaseRow row) {
    final a = row['local_attempt'] as String,
        b = row['remote_attempt'] as String;
    if (bundle.id != row['device_id'] ||
        !DiagnosticHttp.uuid.hasMatch(a) ||
        !DiagnosticHttp.uuid.hasMatch(b)) {
      throw BundleFailure.invalid;
    }
    return TrustedPeer(
      bundle,
      row['local_id'] as String,
      a,
      b,
      DateTime.fromMillisecondsSinceEpoch(row['paired_at'] as int, isUtc: true),
    );
  }

  /// This single statement is the trust commit. No existing active pin can
  /// be replaced. Only the mutual approval path calls this operation.
  Future<void> recordApproval(TrustedPeer peer) async {
    final changed = await _db.execute(
      '''
INSERT INTO peer_trust(device_id,bundle,local_id,local_attempt,remote_attempt,paired_at)
SELECT ?,?,?,?,?,? WHERE (SELECT count(*) FROM peer_trust WHERE revoked_at IS NULL) < ?
ON CONFLICT(device_id) DO UPDATE SET bundle=excluded.bundle, local_id=excluded.local_id,
  local_attempt=excluded.local_attempt,remote_attempt=excluded.remote_attempt,
  paired_at=excluded.paired_at,revoked_at=NULL
WHERE peer_trust.revoked_at IS NOT NULL AND peer_trust.local_attempt<>excluded.local_attempt
''',
      [
        peer.id,
        peer.bundle.encode(),
        peer.localId,
        peer.localAttempt,
        peer.remoteAttempt,
        peer.pairedAt.millisecondsSinceEpoch,
        capacity,
      ],
    );
    if (changed != 1) throw BundleFailure.changed;
  }

  Future<void> revoke(String id) async {
    final changed = await _db.execute(
      'UPDATE peer_trust SET revoked_at=? WHERE device_id=? AND revoked_at IS NULL',
      [DateTime.now().millisecondsSinceEpoch, id],
    );
    if (changed == 1) return;
    // A retry after a lost response may find an existing tombstone. Never
    // report success for an ignored write while the trust row is still live.
    final rows = await _db.select(
      'SELECT revoked_at FROM peer_trust WHERE device_id=?',
      [id],
    );
    if (rows.length != 1 || rows.single['revoked_at'] == null) {
      throw BundleFailure.changed;
    }
  }
}
