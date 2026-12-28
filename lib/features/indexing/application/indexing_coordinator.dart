import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../../../core/database/database_service.dart';
import '../../../core/database/database_exception.dart';
import '../data/android/android_file_scanner.dart';
import '../data/android/android_storage_access.dart';
import '../data/windows/windows_file_scanner.dart';
import '../data/indexed_root_repository.dart';
import '../data/index_run_repository.dart';
import '../domain/file_scanner.dart';
import '../domain/indexed_root.dart';
import '../domain/scanned_file.dart';
import '../domain/scan_event.dart';
import '../domain/scan_summary.dart';
import 'indexing_session.dart';

String _token() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// Retrying always reads the current operation and durable registration again.
final class PendingGrantRelease implements Exception {
  PendingGrantRelease._(this.retry, {this.unresolved = false});
  final Future<SafRelease> Function() retry;
  final bool unresolved;
}

final class IndexingCoordinator {
  IndexingCoordinator._(
    this.database,
    this.platform,
    this._scanner,
    this._check, {
    this._storage,
    IndexRunRepository? runs,
    IndexedRootRepository? roots,
  }) : _runs = runs ?? IndexRunRepository(database),
       _roots = roots ?? IndexedRootRepository(database);

  factory IndexingCoordinator.forFixture(
    DatabaseService database,
    IndexedPlatform platform,
    FileScanner scanner,
    Future<bool> Function(String, String?) check, {
    AndroidStorageAccess? storage,
    IndexRunRepository? runs,
    IndexedRootRepository? roots,
  }) => IndexingCoordinator._(
    database,
    platform,
    scanner,
    check,
    storage: storage,
    runs: runs,
    roots: roots,
  );

  static Future<IndexingCoordinator> forApplication(
    DatabaseService database, {
    Iterable<String> additionalPrivatePaths = const [],
  }) async {
    if (Platform.isWindows) {
      final scanner = await WindowsFileScanner.forApplication(
        additionalPrivatePaths: [
          File(database.databasePath).parent.path,
          ...additionalPrivatePaths,
        ],
      );
      return IndexingCoordinator._(
        database,
        IndexedPlatform.windows,
        scanner,
        (locator, _) => scanner.canOpenRoot(locator),
      );
    }
    if (!Platform.isAndroid) {
      throw UnsupportedError('Indexing requires Windows or Android.');
    }
    const storage = AndroidStorageAccess();
    return IndexingCoordinator._(
      database,
      IndexedPlatform.android,
      const AndroidFileScanner(),
      (locator, owner) async =>
          owner != null &&
          await storage.hasPersistedRead(locator, owner: owner),
      storage: storage,
    );
  }

  final DatabaseService database;
  final IndexedPlatform platform;
  final FileScanner _scanner;
  List<String> get protectedPaths =>
      (_scanner as WindowsFileScanner).privatePaths;
  void Function()? onAccessInvalidated;
  final Future<bool> Function(String locator, String? owner) _check;
  final AndroidStorageAccess? _storage;
  final IndexRunRepository _runs;
  final IndexedRootRepository _roots;
  // All coordinators sharing the worker also share one operation slot.
  static final _operations = Expando<Future<void>>();
  ActiveIndexSession? _active;
  Future<void>? _ownOperation;
  bool _disposed = false;
  Object _generation = Object();

  /// Invalidate in-flight sharing checks across any registration, refresh,
  /// reconciliation or removal, even if it finishes between two awaits.
  Object? get accessGeneration =>
      _disposed || _operations[database] != null ? null : _generation;

  bool _probing = false;

  /// An OS provider can outlive the caller's deadline. Keep the slot until
  /// the underlying probe settles, even after the caller has failed closed.
  Future<bool> availableForSharing(IndexedRoot root) {
    if (_probing) return Future.value(false);
    _probing = true;
    return _probe(root)
        .whenComplete(() => _probing = false)
        .timeout(const Duration(seconds: 2), onTimeout: () => false);
  }

  Future<bool> _probe(IndexedRoot root) async {
    final generation = accessGeneration;
    if (generation == null ||
        root.status != IndexedRootStatus.indexed ||
        root.lastIndexedAt == null ||
        root.platform != platform) {
      return false;
    }
    try {
      final owner = root.safOwner;
      if (platform == IndexedPlatform.android) {
        if (owner == null ||
            owner.isEmpty ||
            (await _roots.forClaim(root.locator, owner))?.safOwner != owner) {
          return false;
        }
        if (_storage != null) {
          return await _storage.probeRoot(root.locator, owner: owner) &&
              generation == accessGeneration;
        }
      }
      return await hasAccess(root) && generation == accessGeneration;
    } catch (_) {
      return false;
    }
  }

  Future<T> _exclusive<T>(Future<T> Function() action) {
    if (_disposed) throw IndexOutcome.disposed;
    if (_operations[database] != null) throw IndexOutcome.busy;
    final done = Completer<void>();
    _generation = Object();
    onAccessInvalidated?.call();
    _ownOperation = _operations[database] = done.future;
    return Future.sync(action).whenComplete(() {
      _operations[database] = null;
      _ownOperation = null;
      done.complete();
    });
  }

  /// Pass the directory explicitly chosen by the local user.
  Future<IndexedRoot> registerWindows(
    String locator,
    String displayName,
  ) async => _exclusive(() async {
    if (platform != IndexedPlatform.windows || !await _check(locator, null)) {
      throw IndexOutcome.unauthorized;
    }
    return _roots.create(
      displayName: displayName,
      locator: locator,
      platform: platform,
      createdAt: DateTime.now(),
    );
  });

  /// Resolve the single native intent under the same lock as root mutations.
  /// Only the exact tree and owner (including conflicts) can affect cleanup.
  Future<SafRelease> reconcile() async => _exclusive(_settle);

  Future<SafRelease> _settle() async {
    final storage = _storage;
    if (storage == null) return SafRelease.absent;
    final path = database.databasePath;
    try {
      final op = await storage.pending(path);
      if (op == null) return SafRelease.absent;
      final root = await _roots.forClaim(op.tree, op.owner);
      final decision = root == null
          ? SafDecision.release
          : root.safOwner == op.owner
          ? SafDecision.keep
          : SafDecision.shared;
      return await storage.settle(path, op, decision);
    } catch (error) {
      throw PendingGrantRelease._(
        reconcile,
        unresolved:
            error is! SafAccessException ||
            error.reason == SafAccessError.invalidRegistry,
      );
    }
  }

  /// A fresh claim makes compensation safe even for a duplicate selection.
  Future<IndexedRoot?> pickAndroid(
    String? displayName, {
    String? initialTree,
  }) async => _exclusive(() async {
    final storage = _storage;
    if (platform != IndexedPlatform.android || storage == null) {
      throw IndexOutcome.unauthorized;
    }
    final owner = 'index-${_token()}';
    String? locator;
    IndexedRoot? registered;
    try {
      locator = await storage.pickTree(
        owner: owner,
        initialTree: initialTree,
        database: database.databasePath,
      );
      if (locator == null) return null;
      if (!await _check(locator, owner)) throw IndexOutcome.unauthorized;
      registered = await _roots.create(
        displayName:
            displayName ?? await storage.folderName(locator, owner: owner),
        locator: locator,
        platform: platform,
        createdAt: DateTime.now(),
        safOwner: owner,
      );
    } catch (_) {
      // A lost INSERT reply can describe a committed registration. Never
      // compensate on the strength of an exception or an unreadable database.
      if (locator != null) {
        try {
          final durable = await _roots.forClaim(locator, owner);
          if (durable?.safOwner == owner) registered = durable;
        } catch (_) {
          throw PendingGrantRelease._(reconcile, unresolved: true);
        }
      }
      if (registered == null) {
        await _settle();
        rethrow;
      }
    }
    await _settle();
    return registered;
  });

  Future<bool> remove(
    String id, {
    void Function()? onRemoved,
  }) async => _exclusive(() async {
    final root = await _roots.getById(id);
    if (root == null) return false;
    if (root.platform != platform) throw IndexOutcome.unauthorized;
    final owner = root.safOwner;
    if (platform != IndexedPlatform.android || owner == null) {
      return _roots.remove(id);
    }
    try {
      await _storage!.prepareRemoval(
        database.databasePath,
        root.locator,
        owner,
      );
      if (!await _roots.remove(id)) {
        throw StateError('Folder deletion was not confirmed.');
      }
    } catch (_) {
      final IndexedRoot? durable;
      try {
        durable = await _roots.getById(id);
      } catch (_) {
        throw PendingGrantRelease._(reconcile, unresolved: true);
      }
      if (durable != null) {
        await _settle();
        rethrow;
      }
    }
    // A slow or failed OS release must not keep deleted search rows visible.
    onRemoved?.call();
    await _settle();
    return true;
  });

  IndexSession refresh(String rootId) {
    final session = ActiveIndexSession(rootId, _token());
    if (_disposed || _operations[database] != null) {
      session.clock.stop();
      session.report(IndexPhase.finished);
      session.completion.complete(
        IndexResult(
          rootId,
          session.runId,
          _disposed ? IndexOutcome.disposed : IndexOutcome.busy,
        ),
      );
      return session;
    }
    _active = session;
    unawaited(
      _exclusive(() => _refresh(session)).then((result) {
        if (identical(_active, session)) _active = null;
        session.clock.stop();
        session.report(IndexPhase.finished);
        session.completion.complete(result);
      }),
    );
    return session;
  }

  Future<IndexResult> _refresh(ActiveIndexSession s) async {
    final id = s.runId;
    var started = false;
    var outcome = IndexOutcome.databaseFailure;
    ScanIssue? issue;
    try {
      final root = await database.admitIndexRequest(
        () => _roots.getById(s.rootId),
      );
      if (root == null) throw IndexOutcome.missingRoot;
      await _authorize(root);
      if (s.cancelled) throw IndexOutcome.cancelled;
      await _runs.begin(id, s.rootId);
      started = true;
      if (s.cancelled) throw IndexOutcome.cancelled;
      s.report(IndexPhase.scanning);
      if (s.cancelled) throw IndexOutcome.cancelled;
      final scan = s.scan = _scanner.scan(root.locator);
      await for (final batch in scan.batches) {
        if (s.cancelled) throw IndexOutcome.cancelled;
        final old = s.progress.value;
        final p = batch.progress;
        if (batch.issues.isNotEmpty) {
          issue = batch.issues.first;
          throw issue.kind == ScanIssueKind.accessDenied
              ? IndexOutcome.unauthorized
              : IndexOutcome.incomplete;
        }
        if (batch.files.length > DatabaseService.maxBatchSize ||
            p.filesDiscovered != old.staged + batch.files.length ||
            p.errors < old.observed.errors ||
            p.directoriesVisited < old.observed.directoriesVisited ||
            p.directoriesSkipped < old.observed.directoriesSkipped ||
            p.filesSkipped < old.observed.filesSkipped ||
            batch.files.any(_invalid)) {
          throw IndexOutcome.invalidScan;
        }
        s.report(IndexPhase.staging, observed: p);
        if (s.cancelled) throw IndexOutcome.cancelled;
        await _runs.stage(id, batch.files);
        s.report(IndexPhase.scanning, observed: p, staged: p.filesDiscovered);
      }
      final summary = await scan.summary;
      issue = summary.terminalIssue;
      if (s.cancelled || summary.status == ScanStatus.cancelled) {
        throw IndexOutcome.cancelled;
      }
      if (issue?.kind == ScanIssueKind.accessDenied) {
        throw IndexOutcome.unauthorized;
      }
      if (summary.status == ScanStatus.rootFailed) {
        throw IndexOutcome.rootFailed;
      }
      if (summary.status != ScanStatus.complete) throw IndexOutcome.incomplete;
      final p = summary.progress, old = s.progress.value.observed;
      if (issue != null ||
          (p.errors != 0 || old.errors != 0) ||
          p.directoriesVisited < 1 ||
          p.filesDiscovered != s.progress.value.staged ||
          p.directoriesVisited != old.directoriesVisited ||
          p.filesSkipped != old.filesSkipped ||
          p.directoriesSkipped != old.directoriesSkipped) {
        throw IndexOutcome.invalidScan;
      }
      s.report(IndexPhase.checkingAccess);
      await _authorize(root);
      if (s.cancelled) throw IndexOutcome.cancelled;
      // Cancellation closes here. SQLite COMMIT is the durable visibility point.
      s.report(IndexPhase.publishing);
      try {
        return await _runs.publish(id, p.filesDiscovered);
      } catch (_) {
        // A transport error may arrive after COMMIT. Resolve from durable state.
        return await _settlePublication(s);
      }
    } on IndexOutcome catch (e) {
      outcome = e;
    } on DatabaseException {
      outcome = IndexOutcome.databaseFailure;
    } catch (_) {
      outcome = IndexOutcome.scannerFailure;
    } finally {
      final scan = s.scan;
      s.scan = null;
      if (scan != null) {
        try {
          await scan.cancel();
        } catch (_) {
          /* Already terminal or detached. */
        }
      }
    }
    if (started) {
      try {
        await _runs.end(id, outcome);
      } catch (_) {
        outcome = IndexOutcome.databaseFailure;
      }
    }
    return IndexResult(s.rootId, id, outcome, issue: issue);
  }

  Future<IndexResult> _settlePublication(ActiveIndexSession s) async {
    try {
      // Reading an already committed success must not require a writable DB.
      final committed = await _runs.lookup(s.runId);
      if (committed != null) return committed;
      await _runs.end(s.runId, IndexOutcome.databaseFailure);
      final result = await _runs.lookup(s.runId);
      if (result != null) return result;
    } on DatabaseException catch (e) {
      if (e.kind == DatabaseError.workerUnavailable ||
          e.kind == DatabaseError.closed) {
        try {
          final recovered = await DatabaseService.open(
            databasePath: database.databasePath,
          );
          try {
            final result = await IndexRunRepository(recovered).lookup(s.runId);
            if (result != null) return result;
          } finally {
            await recovered.close();
          }
        } catch (_) {
          /* Retry lookup on the next successful database open. */
        }
      }
    } catch (_) {
      /* Outcome remains unknown until durable state is readable. */
    }
    return IndexResult(s.rootId, s.runId, IndexOutcome.unresolved);
  }

  /// Keep provider failures distinct from a confirmed lost ownership claim.
  Future<bool> imageAccess(IndexedRoot root) async {
    if (root.platform != platform) return false;
    return _check(root.locator, root.safOwner);
  }

  /// Startup availability check only. A refresh always authorizes again.
  Future<bool> hasAccess(IndexedRoot root) async {
    try {
      await _authorize(root);
      return true;
    } on IndexOutcome {
      return false;
    }
  }

  Future<void> _authorize(IndexedRoot root) async {
    try {
      if (root.platform == platform &&
          await _check(root.locator, root.safOwner)) {
        return;
      }
    } catch (_) {
      /* Adapter diagnostics may contain private values. */
    }
    throw IndexOutcome.unauthorized;
  }

  static bool _invalid(ScannedFile file) =>
      file.locator.isEmpty ||
      file.locator.contains('\u0000') ||
      file.name.trim().isEmpty ||
      file.name.contains('\u0000') ||
      file.extension != scanFileExtension(file.name) ||
      (file.sizeBytes ?? 0) < 0 ||
      (file.modifiedAtEpochMs ?? 0) < -8640000000000000 ||
      (file.modifiedAtEpochMs ?? 0) > 8640000000000000;

  Future<void> dispose() async {
    _disposed = true;
    await _active?.cancel();
    await _ownOperation;
  }
}
