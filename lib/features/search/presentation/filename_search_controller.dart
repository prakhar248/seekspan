import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/database/database_exception.dart';
import '../application/federated_search_coordinator.dart';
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
  FederatedSearchCoordinator? federation;
  List<ResultView> _merged = const [];
  bool get remote => federation?.remote ?? false;
  int get visibleCount => remote ? _merged.length : length;
  ResultView visible(int i) => remote ? _merged[i] : ResultView.local(_rows[i]);
  bool get waiting => loading || (federation?.searching ?? false);

  void attach(SearchNetwork network) {
    federation = FederatedSearchCoordinator(
      network,
      _update,
      () => _reset(_scope),
    );
  }

  void _update() {
    if (_disposed) return;
    _merged = remote ? federation!.merge(_rows) : const [];
    notifyListeners();
  }

  void selectSource(String target) {
    final f = federation;
    if (f == null || _disposed) return;
    if (target != FederatedSearchCoordinator.local &&
        (!f.enabled ||
            f.peers.isEmpty ||
            (target != FederatedSearchCoordinator.all &&
                !f.peers.containsKey(target)))) {
      return;
    }
    f.target = target;
    _reset((text: _scope.text, rootId: null, extension: _scope.extension));
  }

  void refresh() => _reset(_scope);

  void leaveScreen() {
    if (remote) selectSource(FederatedSearchCoordinator.local);
  }

  SearchScope _scope = (text: '', rootId: null, extension: null);
  SearchScope get scope => _scope;
  final _rows = <LocalSearchResult>[];
  int get length => _rows.length;
  LocalSearchResult operator [](int index) => _rows[index];
  SearchCursor? _next;
  bool get localCapped =>
      remote && _next != null && length >= FederatedSearchCoordinator.maxHits;
  bool get hasMore => _next != null && !localCapped;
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

  /// Requery the owner snapshot without sending keystrokes to peers again.
  void imageTextChanged() {
    if (_disposed ||
        _scope.text.trim().isEmpty ||
        _timer?.isActive == true ||
        federation?.includesLocal == false) {
      return;
    }
    _generation++;
    _rows.clear();
    _next = null;
    _loading = true;
    _update();
    _enqueue();
  }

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
    federation?.reset();
    _merged = const [];
    _rows.clear();
    _next = null;
    error = null;
    _loading = value.text.trim().isNotEmpty;
    notifyListeners();
    if (!_loading || _disposed) return;
    if (debounce) {
      _timer = Timer(const Duration(milliseconds: 250), _begin);
    } else {
      _begin();
    }
  }

  void _begin() {
    federation?.start(_scope);
    if (federation?.includesLocal == false) {
      _loading = false;
      _update();
    } else {
      _enqueue();
    }
  }

  void moreSources() {
    if (waiting) return;
    federation?.more(_scope);
    if (hasMore) moreOrRetry();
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
          'Search is busy. Try again shortly.',
        DatabaseException(kind: DatabaseError.invalidInput) =>
          'Use up to 512 characters and a single extension such as pdf.',
        _ => 'Could not search your folders. Retry or reopen Seekspan.',
      };
    } finally {
      if (!_disposed) {
        _running = false;
        if (generation == _generation) {
          _loading = false;
          _update();
        }
        if (_ready) unawaited(_dispatch());
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    federation?.dispose();
    _merged = const [];
    _rows.clear();
    _timer?.cancel();
    super.dispose();
  }
}
