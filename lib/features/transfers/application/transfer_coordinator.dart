import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/database/database_service.dart';
import '../../../core/networking/protocol/diagnostic_http.dart';
import '../../../core/networking/protocol/retrieval.dart';
import '../../../core/networking/transport/diagnostic_transport.dart';
import '../../search/application/federated_search_coordinator.dart';
import '../../search/data/remote_search_handler.dart';
import '../../sharing/application/sharing_service.dart';
import '../data/transfer_storage.dart';

typedef FetchFile = Future<void> Function(
  String peer,
  String id,
  FileRequest request,
  SearchCancellation cancel,
  FileReceiver receiver,
);

/// Local evidence only. A rejected probe does not prove revocation, and a
/// truncated response does not identify the remote reason for stopping.
enum TransferFailure {
  disconnected,
  timeout,
  shutdown,
  policyInvalidated,
  authorizationCheck,
  sourceRead,
  destinationWrite,
  publication,
  protocol,
  integrity,
  unavailable,
  busy,
  cancelled,
  interrupted,
}

enum TransferStep {
  source,
  destination,
  authorization,
  permission,
  send,
  publish,
}

enum TransferPhase {
  selecting,
  connecting,
  authorizing,
  transferring,
  verifying,
  saving,
  completed,
  sent,
  cancelled,
  failed,
  interrupted,
}

final class TransferSession {
  TransferSession._(
    this.id,
    this.device,
    this.name,
    this.total,
    this.result,
    this._abort,
  );
  final String id, device, name;
  final int total;
  final ResultView? result;
  bool get incoming => result != null;
  final VoidCallback _abort;
  final _time = Stopwatch()..start();
  final _done = Completer<void>();
  Duration get elapsed => _time.elapsed;
  Duration _lastUpdate = Duration.zero;
  int _bytes = 0;
  int get bytes => _bytes;
  TransferFailure? _failure;
  TransferFailure? get failure => _failure;

  // Bounded monotonic measurements. Operation latency also includes time
  // waiting for the isolate to run. Never retain native exceptions or inputs.
  final _peaks = <TransferStep, Duration>{};
  Map<TransferStep, Duration> get peaks => Map.unmodifiable(_peaks);
  Duration _lastProgress = Duration.zero, _maxGap = Duration.zero;
  Duration get maxProgressGap => _maxGap;

  Future<T> _measure<T>(TransferStep step, Future<T> Function() work) async {
    final start = elapsed;
    try {
      return await work();
    } catch (_) {
      _failure ??= switch (step) {
        TransferStep.source => TransferFailure.sourceRead,
        TransferStep.destination => TransferFailure.destinationWrite,
        TransferStep.publish => TransferFailure.publication,
        TransferStep.permission ||
        TransferStep.authorization => TransferFailure.authorizationCheck,
        _ => null,
      };
      rethrow;
    } finally {
      final took = elapsed - start;
      if (took > (_peaks[step] ?? Duration.zero)) _peaks[step] = took;
    }
  }

  FileFailure? _error;
  FileFailure? get error => _error;
  bool _cleanupUnconfirmed = false;
  bool get cleanupUnconfirmed => _cleanupUnconfirmed;
  TransferPhase _phase = TransferPhase.connecting;
  TransferPhase get phase => _phase;
  bool _cancelled = false;
  bool get active => _phase.index < TransferPhase.completed.index;
  bool get cancellable =>
      active && !_cancelled && phase != TransferPhase.saving;
}

/// The network and native worker lifetimes are distinct. A cancelled provider
/// operation retains its slot until it has actually unwound.
final class TransferCoordinator extends ChangeNotifier {
  TransferCoordinator(this._storage, this._fetch);
  final TransferStorage Function() _storage;
  final FetchFile _fetch;
  final _sessions = <TransferSession>[];
  List<TransferSession> get sessions => List.unmodifiable(_sessions);
  TransferSession? _incoming, _outgoing;
  bool _closed = false, _preparing = false;
  bool get busy => _incoming != null || _closed;

  void _set(TransferSession s, TransferPhase phase) {
    s._phase = phase;
    if (!s.active) s._time.stop();
    if (!_closed) notifyListeners();
  }

  void _add(TransferSession s, TransferPhase phase) {
    _sessions.insert(0, s);
    if (_sessions.length > 20) {
      _sessions.removeAt(_sessions.lastIndexWhere((x) => !x.active));
    }
    _set(s, phase);
  }

  void _advance(TransferSession s, int count) {
    final now = s.elapsed;
    if (s.bytes > 0 && now - s._lastProgress > s._maxGap) {
      s._maxGap = now - s._lastProgress;
    }
    s._lastProgress = now;
    s._bytes += count;
    if (s.bytes == s.total ||
        s.elapsed - s._lastUpdate >= const Duration(milliseconds: 100)) {
      s._lastUpdate = s.elapsed;
      if (!_closed) notifyListeners();
    }
  }

  void cancel(TransferSession s) {
    if (!_sessions.contains(s) || !s.cancellable) return;
    s._failure ??= TransferFailure.cancelled;
    s._cancelled = true;
    s._abort();
    if (!_closed) notifyListeners();
  }

  void invalidateSource() {
    final s = _outgoing;
    if (s == null || !s.active) return;
    s._failure ??= TransferFailure.policyInvalidated;
    s._abort();
  }

  void _guard(TransferSession s) {
    if (s._cancelled || _closed) throw FileFailure.interrupted;
  }

  void _failed(TransferSession s, Object error, [TransportFailure? stopped]) {
    // A timeout or reset can interrupt a native read, or leave access.current
    // false. Preserve the original transport signal in those cases.
    if (s._failure != TransferFailure.cancelled &&
        s._failure != TransferFailure.shutdown &&
        s._failure != TransferFailure.policyInvalidated) {
      s._failure = switch (stopped ?? error) {
        TransportFailure.timeout ||
        TimeoutException() => TransferFailure.timeout,
        TransportFailure.disconnected => TransferFailure.disconnected,
        TransportFailure.closed => TransferFailure.shutdown,
        TransportFailure.authentication => TransferFailure.authorizationCheck,
        TransportFailure.protocol ||
        FileFailure.framing => TransferFailure.protocol,
        TransportFailure.busy || FileFailure.busy => TransferFailure.busy,
        FileFailure.integrity => TransferFailure.integrity,
        _ =>
          s._failure ??
              switch (error) {
                FileFailure.unavailable ||
                TransportFailure.scope => TransferFailure.unavailable,
                FileFailure.storage =>
                  s.incoming
                      ? TransferFailure.destinationWrite
                      : TransferFailure.sourceRead,
                _ => TransferFailure.interrupted,
              },
      };
    }
    if (s._cancelled) {
      _set(s, TransferPhase.cancelled);
      return;
    }
    s._error = switch (error) {
      FileFailure() => error,
      TransportFailure.busy => FileFailure.busy,
      TransportFailure() => FileFailure.interrupted,
      _ => FileFailure.storage,
    };
    _set(
      s,
      s.error == FileFailure.interrupted
          ? TransferPhase.interrupted
          : TransferPhase.failed,
    );
  }

  Future<void> download(ResultView row) async {
    if (busy ||
        row.local != null ||
        row.reference == null ||
        row.size == null) {
      return;
    }
    final token = SearchCancellation();
    final s = _incoming = TransferSession._(
      requestId(),
      row.label,
      row.name,
      row.size!,
      row,
      token.cancel,
    );
    TransferStorage? sink;
    _add(s, TransferPhase.selecting);
    try {
      _guard(s);
      if (!safeDownloadName(s.name) || s.total > maxFileBytes) {
        throw FileFailure.unavailable;
      }
      final destination = sink = _storage();
      if (!await s._measure(
        TransferStep.destination,
        () => destination.stage(s.name, s.total),
      )) {
        _set(s, TransferPhase.cancelled);
        return;
      }
      _guard(s);
      _set(s, TransferPhase.connecting);
      final receiver = FileReceiver(s.id, s.total, (bytes) async {
        _guard(s);
        if (s.phase != TransferPhase.transferring) {
          _set(s, TransferPhase.transferring);
        }
        _guard(s);
        try {
          await s._measure(
            TransferStep.destination,
            () => destination.write(bytes),
          );
        } catch (_) {
          throw FileFailure.storage;
        }
        _advance(s, bytes.length);
      });
      await _fetch(
        row.source,
        s.id,
        FileRequest(row.id, row.reference!),
        token,
        receiver,
      );
      _guard(s);
      _set(s, TransferPhase.verifying);
      final digest = receiver.finish();
      if (s.bytes != s.total ||
          !listEquals(
            digest,
            await s._measure(TransferStep.destination, destination.digest),
          )) {
        throw FileFailure.integrity;
      }
      _guard(s);
      // The TLS operation is over. Android's external picker can now hide
      // the app and disable all networking without suspending a live stream.
      _set(s, TransferPhase.selecting);
      _guard(s);
      if (!await destination.pick()) {
        _set(s, TransferPhase.cancelled);
        return;
      }
      _guard(s);
      _set(s, TransferPhase.saving);
      await s._measure(TransferStep.publish, destination.publish);
      _set(s, TransferPhase.completed);
    } catch (e) {
      _failed(s, e);
    } finally {
      try {
        await sink?.close();
      } catch (_) {
        // A close error does not undo a committed save.
        s._cleanupUnconfirmed = true;
      }
      _incoming = null;
      s._done.complete();
      if (!_closed) notifyListeners();
    }
  }

  RetrievalHandler serve(
    DatabaseService db,
    RemoteSearchHandler search,
    String Function(String) label,
  ) => (connection, request, sender) async {
    if (_preparing || _outgoing != null || _closed || !connection.live) return;
    _preparing = true;
    TransferSession? session;
    TransferStorage? source;
    var started = false;
    try {
      final roots = await db.select('SELECT root_id FROM files WHERE id=?', [
        request.file,
      ]);
      if (roots.length != 1 || !connection.live) return;
      final root = roots.single['root_id'] as String;
      final access = await search.sharing.authorize(
        connection,
        Capability.retrieveFile,
        rootId: root,
      );
      if (access is! Allowed ||
          !access.belongsTo(db) ||
          !search.matches(access, request)) {
        return;
      }
      final row = (await db.select(
        '''
          SELECT r.locator AS tree,r.saf_owner,f.locator,f.relative_path,f.name,f.size_bytes,
                 f.modified_at,f.mime_type,f.object_evidence
          FROM files f JOIN indexed_roots r ON r.id=f.root_id
          JOIN peer_root_grants g ON g.root_id=r.id JOIN peer_trust t ON t.device_id=g.device_id
          CROSS JOIN sharing_state s
          WHERE f.id=? AND r.id=? AND g.search_metadata=1 AND g.retrieve_file=1
            AND t.device_id=? AND t.local_attempt=? AND t.revoked_at IS NULL
            AND r.status='indexed' AND r.last_indexed_at IS NOT NULL AND s.revision=?
          ''',
        [
          request.file,
          root,
          access.deviceId,
          access.relationship,
          access.revision,
        ],
      )).single;
      final size = row['size_bytes'] as int;
      if (size < 0 ||
          size > maxFileBytes ||
          row['modified_at'] == null ||
          _closed ||
          !access.current) {
        return;
      }
      final s = session = _outgoing = TransferSession._(
        sender.id,
        label(access.deviceId),
        row['name'] as String,
        size,
        null,
        sender.cancel,
      );
      _add(s, TransferPhase.authorizing);
      final file = source = _storage();
      bool live() => !_closed && !s._cancelled && access.current;
      if (!live()) throw TransportFailure.authentication;
      if (file is AndroidStorage) {
        unawaited(sender.stopped.then((_) => file.interrupt()));
      }
      await s._measure(TransferStep.source, () => file.open(row));
      final clock = Stopwatch()..start();
      var checked = Duration.zero;
      final android = file is AndroidStorage ? file : null;
      const readAge = Duration(milliseconds: 250);
      const readBudget = 4 * transferChunk;
      var readChecked = -readAge;
      var remaining = 0;

      Future<void> checkRead() async {
        if (android == null) return;
        if (!live()) throw TransportFailure.authentication;
        // Count from submission so a delayed channel reply cannot make an
        // old grant observation appear fresh.
        readChecked = clock.elapsed;
        await s._measure(TransferStep.permission, android.checkRead);
        remaining = readBudget;
      }

      Future<void> validate() async {
        checked = clock.elapsed;
        if (!live() ||
            !await s._measure(TransferStep.authorization, access.revalidate) ||
            !live()) {
          throw TransportFailure.authentication;
        }
        await checkRead();
      }

      // A stalled writer cannot use an old successful probe after waking.
      bool admit() =>
          live() &&
          clock.elapsed - checked < const Duration(seconds: 2) &&
          (android == null || clock.elapsed - readChecked < readAge);

      Future<void> refresh() async {
        if (clock.elapsed - checked >= const Duration(seconds: 1)) {
          await validate();
        } else {
          await checkRead();
        }
      }

      await validate();
      _set(s, TransferPhase.transferring);
      started = true;
      await sender.send(fileHeader(s.id, size), admit, refresh: refresh);
      while (s.bytes < size) {
        if (!live()) throw TransportFailure.authentication;
        final n = (size - s.bytes).clamp(1, transferChunk);
        final bytes = await s._measure(TransferStep.source, () => file.read(n));
        if (bytes.length != n) throw FileFailure.storage;
        if (clock.elapsed - checked >= const Duration(seconds: 1)) {
          await validate();
        } else if (android != null && remaining < n) {
          await checkRead();
        }
        await s._measure(
          TransferStep.send,
          () => sender.send(bytes, admit, refresh: refresh),
        );
        // Charge the entire chunk even if a partial write needed a fresh
        // check. This may probe early, never late.
        if (android != null) remaining -= n;
        _advance(s, n);
      }
      _set(s, TransferPhase.verifying);
      final digest = await s._measure(TransferStep.source, file.digest);
      if (digest.length != 32) throw FileFailure.integrity;
      await validate();
      await sender.send(digest, admit, refresh: refresh);
      _set(s, TransferPhase.sent);
    } catch (e) {
      if (session != null) _failed(session, e, sender.stopReason);
      if (started) sender.cancel();
    } finally {
      try {
        await source?.close();
      } catch (_) {
        session?._cleanupUnconfirmed = true;
        if (!_closed) notifyListeners();
      }
      _preparing = false;
      _outgoing = null;
      session?._done.complete();
    }
  };

  Future<void> close() async {
    _closed = true;
    final active = [?_outgoing, ?_incoming];
    for (final s in active) {
      if (s.cancellable) {
        s._failure ??= TransferFailure.shutdown;
        s._abort();
      }
    }
    await Future.wait(active.map((s) => s._done.future));
    dispose();
  }
}
