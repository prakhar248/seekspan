import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../indexing/data/indexed_root_repository.dart';
import '../../indexing/domain/indexed_root.dart';
import '../data/image_source.dart';
import '../data/ocr_repository.dart';
import '../domain/recognizer.dart';

/// Application-scoped consumer of committed scan observations. One outstanding
/// job and a coalesced wake-up. SQLite holds the backlog across restarts.
class OcrController extends ChangeNotifier {
  OcrController(
    this.store,
    this.create,
    this.read,
    this.authorized, {
    required this.changed,
    required this.invalidate,
  });
  final OcrRepository store;
  final Recognizer Function() create;
  final ImageSource read;
  final Future<bool> Function(IndexedRoot) authorized;
  final VoidCallback changed, invalidate;
  OcrStatus status = (
    enabled: false,
    roots: <String>{},
    counts: <String, int>{},
  );
  bool saving = false, working = false;
  String? error;
  int _generation = 0;
  bool _visible = true, _indexing = false, _closed = false, _requested = false;
  Future<void>? _active;
  Future<void>? get active => _active;
  Timer? _timer;
  bool get _blocked => _closed || saving || !_visible || _indexing;
  void _notify() {
    if (!_closed) notifyListeners();
  }

  void visible(bool value) {
    _visible = value;
    wake();
  }

  void indexing(bool value) {
    _indexing = value;
    wake();
  }

  DateTime? _coolUntil;
  void memoryPressure() {
    _coolUntil = DateTime.now().add(const Duration(minutes: 1));
    wake();
  }

  void wake() {
    _generation++;
    _timer?.cancel();
    _requested = false;
    if (_blocked) return;
    final remaining = _coolUntil?.difference(DateTime.now());
    if (remaining != null && remaining > Duration.zero) {
      _timer = Timer(remaining, wake);
      return;
    }
    _requested = true;
    _start();
  }

  void _start() {
    if (_active != null || _blocked || !_requested) return;
    _requested = false;
    _active = _drain(_generation).whenComplete(() {
      _active = null;
      _start();
    });
  }

  Future<void> _load() async {
    status = await store.status();
    _notify();
  }

  Future<void> _change(
    Future<void> Function() action, {
    bool withdraw = false,
  }) async {
    if (saving || _closed) return;
    saving = true;
    error = null;
    wake();
    if (withdraw) invalidate();
    _notify();
    try {
      await action();
      if (withdraw) changed();
      await _load();
    } catch (_) {
      error = 'Could not confirm this change. Check free space and reopen Seekspan.';
    } finally {
      saving = false;
      _notify();
      if (error == null) wake();
    }
  }

  Future<void> enable(bool value) => _change(() => store.enable(value));
  Future<void> folder(String id, bool value) => _change(
    () => value ? store.enroll(id) : store.remove(id),
    withdraw: !value,
  );
  Future<void> clear() => _change(() => store.remove(), withdraw: true);
  Future<void> rebuild({bool failuresOnly = false}) => _change(
    () => store.rebuild(failuresOnly: failuresOnly),
    withdraw: !failuresOnly,
  );

  Future<bool> _check(IndexedRoot root) async {
    if (await authorized(root)) return true;
    if (_closed) return false;
    invalidate();
    await store.remove(root.id);
    changed();
    return false;
  }

  Future<void> _drain(int generation) async {
    bool cancelled() => _blocked || generation != _generation;
    Recognizer? api;
    var published = false;
    final progress = Stopwatch()..start();
    try {
      await _load();
      for (final id in status.roots) {
        if (cancelled()) return;
        final root = await IndexedRootRepository(store.db).getById(id);
        if (root != null && !await _check(root)) await _load();
      }
      if (!status.enabled || status.roots.isEmpty) return;
      while (!cancelled()) {
        final job = await store.claim();
        if (job == null) {
          final due = await store.nextRetry();
          if (!cancelled() && due != null) {
            final delay = (due - DateTime.now().millisecondsSinceEpoch).clamp(
              250,
              30000,
            );
            _timer = Timer(Duration(milliseconds: delay), wake);
          }
          break;
        }
        var settled = false;
        try {
          if (cancelled()) break;
          if (!working) {
            working = true;
            _notify();
          }
          Recognition? result;
          OcrFailure? failure;
          try {
            if (!await _check(job.root) || cancelled()) continue;
            final bytes = await read(job, cancelled);
            if (cancelled()) break;
            if (api == null) {
              api = create();
              await api.initialize();
            }
            if (cancelled()) break;
            result = await api.recognize(
              bytes,
              job.file['extension'] as String,
            );
          } on OcrFailure catch (e) {
            if (e == OcrFailure.engine) rethrow;
            if (e == OcrFailure.cancelled) break;
            failure = e;
          } catch (_) {
            failure = OcrFailure.unavailable;
          }
          if (cancelled() || !await _check(job.root) || cancelled()) continue;
          settled = await store.finish(job, result: result, error: failure);
          published |= settled && result != null && result.text.isNotEmpty;
        } finally {
          if (!settled) await store.release(job.ticket);
        }
        if (progress.elapsedMilliseconds >= 1000) {
          await _load();
          progress.reset();
          if (published) {
            changed();
            published = false;
          }
        }
      }
    } catch (_) {
      error = 'Image reading stopped. Check access, installed files and free space, then retry.';
    } finally {
      try {
        await api?.close();
        if (!_closed) await _load();
      } catch (_) {
        error = 'Could not confirm progress. Reopen Seekspan to recover.';
      }
      if (published && !_closed) changed();
      working = false;
      _notify();
    }
  }

  Future<void> close() async {
    _closed = true;
    _timer?.cancel();
    await _active;
    dispose();
  }
}
