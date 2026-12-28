import 'dart:async';

import '../../../core/database/database_service.dart';
import '../../../core/networking/transport/diagnostic_transport.dart';
import '../../devices/application/pairing_policy.dart';
import '../../devices/data/peer_registry.dart';
import '../../indexing/application/indexing_coordinator.dart';
import '../data/sharing_repository.dart';

export '../data/sharing_repository.dart' show Grant;

enum Capability { searchMetadata, retrieveFile }

/// Local diagnostics only. Never put a reason, scope or root ID on the wire.
enum SharingIssue implements Exception {
  unavailable,
  busy,
  untrusted,
  noGrant,
  storage,
  stale,
  unconfirmed,
}

sealed class AccessDecision {
  const AccessDecision();
}

final class Denied extends AccessDecision {
  const Denied(this.reason);
  final SharingIssue reason;
  String get remoteCode => 'not_available';
}

/// Short-lived, in-process evidence. A successful lookup alone cannot release
/// a response. Revalidate, then check [current] in the turn that submits it.
final class Allowed extends AccessDecision {
  Allowed._(
    this._owner,
    this._connection,
    this._peer,
    this.capability,
    this._filter,
    this.revision,
    this._epoch,
    this._generation,
    Set<String> ids,
    Set<String> eligible,
  ) : retrievalRoots = Set.unmodifiable(eligible),
      rootIds = Set.unmodifiable(ids);

  final SharingService _owner;
  final AuthenticatedPeer _connection;
  final TrustedPeer _peer;
  final Capability capability;
  final String? _filter;
  final int revision, _epoch;
  final Object _generation;
  final Set<String> rootIds, retrievalRoots;

  String get deviceId => _peer.id;
  String get relationship => _peer.localAttempt;
  bool belongsTo(DatabaseService db) => identical(db, _owner._store.database);
  bool get current => _owner._live(_connection, _peer, _epoch, _generation);

  Future<bool> revalidate() async {
    if (!current) return false;
    // Search can start its next check before the waiting transfer resumes.
    // Re-sample both slots after every wake, sharing one total wait budget.
    // There is no yield between observing them free and claiming checking.
    if (capability == Capability.retrieveFile) {
      const budget = Duration(milliseconds: 250);
      final wait = Stopwatch()..start();
      while (true) {
        final pending = [
          for (final slot in [_Slot.checking, _Slot.listing])
            if (_owner._active[slot] case final op?) op.future,
        ];
        if (pending.isEmpty) break;
        final remaining = budget - wait.elapsed;
        if (remaining <= Duration.zero) return false;
        try {
          await Future.wait(pending).timeout(remaining);
        } on TimeoutException {
          return false;
        }
        if (!current || wait.elapsed >= budget) return false;
      }
    }
    final next = await _owner.authorize(
      _connection,
      capability,
      rootId: _filter,
    );
    return current &&
        next is Allowed &&
        next.revision == revision &&
        next.rootIds.length == rootIds.length &&
        next.rootIds.containsAll(rootIds);
  }
}

typedef FolderPolicy = ({
  String id,
  String label,
  DateTime? indexed,
  Grant grant,
  bool available,
});
typedef SharingPage = ({
  int revision,
  int total,
  bool hasNext,
  List<FolderPolicy> folders,
});

enum _Slot { listing, writing, checking }

/// Application-scoped. Only local UI commands take a TrustedPeer. An operation
/// on behalf of a remote caller always takes the live transport capability.
final class SharingService {
  SharingService(this._store, this._trust, this._index, this._networkEnabled) {
    if (!identical(_store.database, _index.database)) throw ArgumentError();
  }
  final SharingRepository _store;
  final PairingPolicy _trust;
  final IndexingCoordinator _index;
  final bool Function() _networkEnabled;
  static const maxGrants = SharingRepository.maxGrants;
  final _active = <_Slot, Completer<void>>{};
  int _epoch = 0;
  void Function()? onInvalidated;
  bool _closed = false;

  // Invalidate already framed search replies before deleting sensitive text.
  // The durable revision also invalidates continuations and read-back checks.
  void invalidateImageAccess() {
    _epoch++;
    onInvalidated?.call();
  }

  bool canConfigure(TrustedPeer peer) =>
      !_closed && _store.database.isOpen && _trust.current(peer);

  Future<T> _run<T>(_Slot slot, Future<T> Function() work) async {
    if (_closed) throw SharingIssue.unavailable;
    if (_active.containsKey(slot)) throw SharingIssue.busy;
    final done = _active[slot] = Completer<void>();
    try {
      return await work();
    } finally {
      _active.remove(slot);
      done.complete();
    }
  }

  Future<SharingPage> list(TrustedPeer peer, {int page = 0}) =>
      _run(_Slot.listing, () async {
        if (!canConfigure(peer)) throw SharingIssue.untrusted;
        if (page < 0 || page > 0x7fffffff) throw ArgumentError();
        final snapshot = await _store.read(peer, page: page);
        final folders = <FolderPolicy>[];
        for (final item in snapshot.rows.take(SharingRepository.pageSize)) {
          if (!canConfigure(peer)) throw SharingIssue.untrusted;
          folders.add((
            id: item.root.id,
            label: item.root.displayName,
            indexed: item.root.lastIndexedAt,
            grant: item.grant,
            available: await _index.availableForSharing(item.root),
          ));
        }
        if (await _store.revision(peer) != snapshot.revision ||
            !canConfigure(peer)) {
          throw SharingIssue.stale;
        }
        return (
          revision: snapshot.revision,
          total: snapshot.count,
          hasNext: snapshot.rows.length > folders.length,
          folders: List<FolderPolicy>.unmodifiable(folders),
        );
      });

  Future<void> setGrant(
    TrustedPeer peer,
    String rootId,
    Grant grant, {
    required int revision,
  }) => _change(peer, rootId, grant, revision);

  Future<void> withdrawAll(TrustedPeer peer, {required int revision}) =>
      _change(peer, null, Grant.none, revision);

  Future<void> _change(
    TrustedPeer peer,
    String? id,
    Grant grant,
    int revision,
  ) => _run(_Slot.writing, () async {
    if (!canConfigure(peer)) throw SharingIssue.untrusted;
    // Fence outstanding work before submission. Never replay a write after
    // a missing acknowledgement. Resolve the intended state by durable read.
    _epoch++;
    onInvalidated?.call();
    try {
      await _store.write(peer, id, grant, revision);
    } catch (_) {
      // A lost reply and a rollback need the same read-back.
    }
    try {
      final saved = await _store.read(
        peer,
        rootId: id,
        grantedOnly: id == null,
      );
      if (!canConfigure(peer)) throw SharingIssue.untrusted;
      if (id == null
          ? saved.count == 0
          : saved.rows.length == 1 && saved.rows.single.grant == grant) {
        return;
      }
    } catch (_) {
      // Don't report a change without evidence, including on worker loss.
    }
    throw SharingIssue.unconfirmed;
  });

  bool _live(
    AuthenticatedPeer connection,
    TrustedPeer peer,
    int epoch,
    Object generation,
  ) =>
      !_closed &&
      _epoch == epoch &&
      !_active.containsKey(_Slot.writing) &&
      _index.accessGeneration == generation &&
      _networkEnabled() &&
      _store.database.isOpen &&
      identical(_trust.resolve(connection), peer);

  /// Omit rootId only to obtain the full eligible metadata scope. A supplied
  /// root can only narrow it. Retrieval always needs a specific registration.
  Future<AccessDecision> authorize(
    AuthenticatedPeer connection,
    Capability capability, {
    String? rootId,
  }) async {
    try {
      return await _run<AccessDecision>(_Slot.checking, () async {
        final peer = _trust.resolve(connection);
        if (peer == null) return const Denied(SharingIssue.untrusted);
        final epoch = _epoch;
        final generation = _index.accessGeneration;
        if (generation == null || !_live(connection, peer, epoch, generation)) {
          return const Denied(SharingIssue.unavailable);
        }
        if ((capability == Capability.retrieveFile && rootId == null) ||
            (rootId != null && !RegExp(r'^[0-9a-f]{32}$').hasMatch(rootId))) {
          return const Denied(SharingIssue.noGrant);
        }
        final snapshot = await _store.read(
          peer,
          grantedOnly: true,
          rootId: rootId,
        );
        if (snapshot.count > maxGrants) {
          return const Denied(SharingIssue.storage);
        }
        final ids = <String>{}, eligible = <String>{};
        for (final item in snapshot.rows) {
          if (!_live(connection, peer, epoch, generation)) {
            return const Denied(SharingIssue.stale);
          }
          if (item.grant == Grant.none ||
              (capability == Capability.retrieveFile &&
                  !item.grant.downloads)) {
            continue;
          }
          if (await _index.availableForSharing(item.root)) {
            ids.add(item.root.id);
            if (item.grant.downloads) {
              eligible.add(item.root.id);
            }
          }
        }
        if (ids.isEmpty) return const Denied(SharingIssue.noGrant);
        if (await _store.revision(peer) != snapshot.revision ||
            !_live(connection, peer, epoch, generation)) {
          return const Denied(SharingIssue.stale);
        }
        return Allowed._(
          this,
          connection,
          peer,
          capability,
          rootId,
          snapshot.revision,
          epoch,
          generation,
          ids,
          eligible,
        );
      });
    } on SharingIssue catch (reason) {
      return Denied(reason);
    } catch (_) {
      return const Denied(SharingIssue.storage);
    }
  }

  Future<void> close() async {
    _closed = true;
    onInvalidated?.call();
    await Future.wait(_active.values.map((op) => op.future));
  }
}
