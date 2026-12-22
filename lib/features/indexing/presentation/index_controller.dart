import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/database/database_exception.dart';
import '../application/indexing_coordinator.dart';
import '../application/indexing_session.dart';
import '../data/android/android_storage_access.dart';
import '../domain/folder_summary.dart';

class IndexController extends ChangeNotifier {
  IndexController({
    required this.pick,
    required this.start,
    required this.unregister,
    required this.read,
    required this.changed,
    required this.lookup,
    this.android = false,
    this.reload,
    this._pending,
    Iterable<FolderSummary> initial = const [],
  }) : folders = {for (final folder in initial) folder.id: folder};

  final Future<FolderSummary?> Function() pick;
  final IndexSession Function(String) start;
  final Future<bool> Function(String) unregister;
  final Future<FolderSummary> Function(String) read;
  final void Function({String? removedId}) changed;
  final Future<IndexResult?> Function(String runId) lookup;
  final bool android;
  final Future<List<FolderSummary>> Function()? reload;
  final Map<String, FolderSummary> folders;
  IndexSession? _session;
  IndexSession? get session => _session;
  PendingGrantRelease? _pending;
  bool get unresolved => _pending?.unresolved ?? false;
  bool get needsRelease => _pending != null;
  bool _disposed = false;
  bool busy = false;
  bool cancelling = false;
  String? error;

  bool get canCancel =>
      !cancelling &&
      switch (_session?.progress.value.phase) {
        null || IndexPhase.publishing || IndexPhase.finished => false,
        _ => true,
      };

  void cancel() {
    if (!canCancel || _disposed) return;
    cancelling = true;
    unawaited(_session!.cancel());
    notifyListeners();
  }

  Future<void> add() => _exclusive(() async {
    final folder = await pick();
    if (_disposed || folder == null) return;
    folders[folder.id] = folders[folder.id] ?? folder;
    await _scan(folder.id);
  });

  Future<void> refresh(String id) => _exclusive(() => _scan(id));

  Future<void> _scan(String id) async {
    final session = _session = start(id);
    notifyListeners();
    final result = await session.result;
    if (_disposed) return;
    _session = null;
    final outcome = result.outcome;
    final folder = folders[id]!;
    if (outcome == IndexOutcome.success || outcome == IndexOutcome.unresolved) {
      changed();
      // An earlier successful run for this root cannot resolve this run.
      try {
        if (outcome == IndexOutcome.unresolved) {
          final durable = await lookup(result.runId);
          if (_disposed) return;
          if (durable == null || durable.rootId != id) {
            folders[id] = folder.withOutcome(IndexOutcome.unresolved);
            return;
          }
        }
        final fresh = await read(id);
        if (!_disposed) folders[id] = fresh;
      } catch (_) {
        if (_disposed) return;
        folders[id] = folder.withOutcome(IndexOutcome.unresolved);
        error = 'Could not reload folder details. Reopen Seekspan to check your folders.';
      }
      return;
    }
    folders[id] = folder.withOutcome(outcome);
  }

  Future<void> remove(String id) => _exclusive(() async {
    try {
      await unregister(id);
    } on PendingGrantRelease catch (failure) {
      if (!_disposed && failure.unresolved) changed();
      rethrow;
    } catch (_) {
      if (!_disposed) {
        error = 'Could not confirm removal. Retry removal or reopen Seekspan.';
        try {
          final latest = await read(id);
          if (!_disposed) folders[id] = latest;
        } catch (_) {
          if (!_disposed) changed();
        }
      }
      return;
    }
    removed(id);
  });

  void removed(String id) {
    if (_disposed || folders.remove(id) == null) return;
    changed(removedId: id);
    notifyListeners();
  }

  Future<void> retryRelease() => _exclusive(() async {
    await _pending?.retry();
    if (_disposed) return;
    final latest = await reload?.call();
    if (_disposed) return;
    if (latest != null) {
      final previous = folders.keys.toSet();
      folders
        ..clear()
        ..addEntries(latest.map((row) => MapEntry(row.id, row)));
      changed(removedId: previous.difference(folders.keys.toSet()).firstOrNull);
    }
    _pending = null;
  }, releasing: true);

  Future<void> _exclusive(
    Future<void> Function() action, {
    bool releasing = false,
  }) async {
    if (_disposed || busy || (needsRelease && !releasing)) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await action();
    } on PendingGrantRelease catch (failure) {
      if (!_disposed) _pending = failure;
    } catch (failure) {
      if (!_disposed) {
        error = switch (failure) {
          DatabaseException(kind: DatabaseError.constraintViolation) =>
            'This folder is already registered. Refresh it from the list.',
          IndexOutcome.busy ||
          DatabaseException(kind: DatabaseError.busy) ||
          SafAccessException(
            reason: SafAccessError.busy,
          ) => 'Scanner busy. Try again shortly.',
          SafAccessException(reason: SafAccessError.unsupportedProvider) =>
            'Choose a local folder from device storage.',
          SafAccessException(
            reason: SafAccessError.temporaryGrant ||
                SafAccessError.persistenceFailed,
          ) =>
            'Android could not save read access. Choose another local folder.',
          SafAccessException(reason: SafAccessError.accessDenied) =>
            'Read access was denied.',
          IndexOutcome.unauthorized =>
            android
                ? 'Read access unavailable. Choose a local folder and allow read access.'
                : 'Access unavailable. Choose a folder on this PC, such as Documents. Avoid shortcuts, entire drives and app folders. Windows requires an NTFS drive.',
          _ => 'Could not complete the folder operation. Check access and try again.',
        };
      }
    } finally {
      if (!_disposed) {
        busy = false;
        cancelling = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
