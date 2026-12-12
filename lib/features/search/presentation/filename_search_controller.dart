import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/database/database_exception.dart';
import '../domain/search_page.dart';

typedef PageLookup = Future<SearchPage> Function(
  SearchScope scope,
  SearchCursor? after,
  int requestId,
);

/// At most one worker request and one replaceable intent. Generation changes
/// immediately, including while the next keystroke is still being debounced.
class FilenameSearchController extends ChangeNotifier {
  FilenameSearchController(this._lookup);
  final PageLookup _lookup;
  SearchScope _scope = (text: '', rootId: null, extension: null);
  SearchScope get scope => _scope;
  final _rows = <LocalSearchResult>[];
  int get length => _rows.length;
  LocalSearchResult operator [](int index) => _rows[index];
  SearchCursor? _next;
  bool get hasMore => _next != null;
  bool get loading => _loading;
  bool _loading = false, _running = false, _ready = false, _disposed = false;
  int _generation = 0, _requestId = 0;
  int get generation => _generation;
  Timer? _timer;
  String? error;

  void type(String text) => _reset((
    text: text,
    rootId: _scope.rootId,
    extension: _scope.extension,
  ), debounce: true);
  void clearFilters() =>
      _reset((text: _scope.text, rootId: null, extension: null));
  void filterRoot(String? id) =>
      _reset((text: _scope.text, rootId: id, extension: _scope.extension));
  void filterExtension(String? extension) => _reset((
    text: _scope.text,
    rootId: _scope.rootId,
    extension: extension,
  ), debounce: true);

  void indexChanged({String? removedId}) {
    if (removedId != null && _scope.rootId == removedId) {
      filterRoot(null);
    } else {
      _reset(_scope);
    }
  }

  void _reset(SearchScope value, {bool debounce = false}) {
    if (_disposed) return;
    _generation++;
    _scope = value;
    _timer?.cancel();
    _ready = false;
    _rows.clear();
    _next = null;
    error = null;
    _loading = value.text.trim().isNotEmpty;
    notifyListeners();
    if (!_loading || _disposed) return;
    if (debounce) {
      _timer = Timer(const Duration(milliseconds: 250), _enqueue);
    } else {
      _enqueue();
    }
  }

  void moreOrRetry() {
    if (_disposed || _loading || (!hasMore && error == null)) return;
    _loading = true;
    error = null;
    notifyListeners();
    _enqueue();
  }

  void _enqueue() {
    _ready = true;
    unawaited(_dispatch());
  }

  Future<void> _dispatch() async {
    if (_disposed || _running || !_ready) return;
    _ready = false;
    _running = true;
    final generation = _generation;
    final id = ++_requestId;
    try {
      final page = await _lookup(_scope, _next, id);
      if (_disposed || generation != _generation) return;
      if (page.requestId != id) {
        error = 'Search response expired. Try again.';
        return;
      }
      _rows.addAll(page.results);
      _next = page.next;
    } catch (failure) {
      if (_disposed || generation != _generation) return;
      error = switch (failure) {
        DatabaseException(kind: DatabaseError.busy) =>
          'The index is busy. Try again shortly.',
        DatabaseException(kind: DatabaseError.invalidInput) =>
          'Use up to 512 characters and a single extension such as pdf.',
        _ => 'Could not search the index. Retry or reopen Seekspan.',
      };
    } finally {
      if (!_disposed) {
        _running = false;
        if (generation == _generation) {
          _loading = false;
          notifyListeners();
        }
        if (_ready) unawaited(_dispatch());
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
