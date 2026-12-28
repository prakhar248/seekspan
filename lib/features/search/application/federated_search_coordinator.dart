import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../../core/filename.dart';
import '../../../core/networking/protocol/search_message.dart';
import '../../../core/networking/transport/diagnostic_transport.dart';
import '../domain/search_page.dart';

abstract interface class SearchNetwork implements Listenable {
  bool get enabled;
  Map<String, String> get searchPeers;
  Future<SearchReply> requestPage(
    String id,
    SearchRequest request,
    SearchCancellation cancel,
  );
}

enum PeerStatus {
  searching,
  responded,
  empty,
  offline,
  timeout,
  authentication,
  unavailable,
  invalid,
}

final class SourcePage {
  SourcePage(this.id, this.label);
  final String id, label;
  PeerStatus status = PeerStatus.searching;
  final _hits = <SearchHit>[];
  String? _next;
  bool get failed => status.index >= PeerStatus.offline.index;
  bool get capped =>
      _hits.length >= FederatedSearchCoordinator.maxHits && _next != null;
  bool get more => _next != null && !capped && status == PeerStatus.responded;
}

/// The view never promotes remote data to a local index observation.
final class ResultView {
  ResultView.local(LocalSearchResult row)
    : reference = null,
      local = row,
      source = '',
      label = 'This device',
      name = row.name,
      folded = foldName(row.name),
      id = row.fileId,
      extension = row.extension,
      size = row.sizeBytes,
      modified = row.modifiedAt,
      snippet = row.snippet,
      match = row.match;
  ResultView.remote(SourcePage page, SearchHit row)
    : reference = row.reference,
      local = null,
      source = page.id,
      label = page.label,
      name = row.name,
      folded = row.folded,
      id = row.id,
      extension = row.extension,
      size = row.size,
      modified = row.modifiedMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(row.modifiedMs!, isUtc: true),
      snippet = row.snippet,
      match = row.match;
  final LocalSearchResult? local;
  final String? reference, snippet;
  final String label, source, name, folded, id, extension;
  final int? size;
  final DateTime? modified;
  final FilenameMatch match;

  int compare(ResultView other) {
    final band = match.index.compareTo(other.match.index);
    if (band != 0) return band;
    final order = compareFolded(folded, other.folded);
    if (order != 0) return order;
    final device = source.compareTo(other.source);
    return device != 0 ? device : id.compareTo(other.id);
  }
}

/// The controller owns the generation and debounce. A round requests at
/// most one page per source and publishes each completion independently.
final class FederatedSearchCoordinator {
  FederatedSearchCoordinator(this.network, this.changed, this.invalidated)
    : enabled = network.enabled,
      peers = network.searchPeers {
    network.addListener(_observe);
  }
  static const maxHits = 100;
  static const all = 'all', local = 'local';
  final SearchNetwork network;
  final VoidCallback changed, invalidated;
  Map<String, String> peers;
  bool enabled;
  String target = local;
  bool get includesLocal => target == all || target == local;
  bool get remote => target != local;
  final pages = <SourcePage>[];
  final _calls = <SearchCancellation>{};
  int _round = 0;
  Timer? _deadline;
  bool get searching => pages.any((p) => p.status == PeerStatus.searching);
  bool get partial => pages.any((p) => p.failed);
  bool get hasMore => pages.any((p) => p.more);

  void _observe() {
    final next = network.searchPeers;
    if (enabled == network.enabled && mapEquals(peers, next)) return;
    enabled = network.enabled;
    peers = next;
    if (remote) {
      // New trust must never silently expand an existing query's audience.
      target = local;
      invalidated();
    } else {
      changed();
    }
  }

  void reset() {
    _round++;
    _deadline?.cancel();
    for (final c in _calls) {
      c.cancel();
    }
    _calls.clear();
    pages.clear();
  }

  void start(SearchScope scope) {
    if (!remote || !enabled || !network.enabled) return;
    for (final p in peers.entries) {
      if (target == all || target == p.key) {
        pages.add(SourcePage(p.key, p.value));
      }
    }
    _run(scope, pages.toList());
  }

  void more(SearchScope scope) {
    if (searching) return;
    final queue = pages.where((p) => p.more).toList();
    for (final page in queue) {
      page.status = PeerStatus.searching;
    }
    _run(scope, queue);
  }

  void _fail(SourcePage page, PeerStatus status) {
    page.status = status;
    page._hits.clear();
    page._next = null;
  }

  void _run(SearchScope scope, List<SourcePage> queue) {
    if (queue.isEmpty) return;
    final round = ++_round;
    _deadline = Timer(const Duration(seconds: 9), () {
      _round++;
      for (final call in _calls) {
        call.cancel();
      }
      _calls.clear();
      for (final p in pages) {
        if (p.status == PeerStatus.searching) _fail(p, PeerStatus.timeout);
      }
      changed();
    });
    changed();
    Future<void> work() async {
      while (round == _round && queue.isNotEmpty) {
        final page = queue.removeAt(0);
        final call = SearchCancellation();
        _calls.add(call);
        try {
          final req = SearchRequest(
            scope.text,
            extension: scope.extension,
            cursor: page._next,
            imageText: imageQuery(scope.text.trim()),
          );
          final reply = await network
              .requestPage(page.id, req, call)
              .timeout(
                const Duration(seconds: 4),
                onTimeout: () {
                  call.cancel();
                  throw TransportFailure.timeout;
                },
              );
          if (round != _round) return;
          if (!reply.available) {
            _fail(page, PeerStatus.unavailable);
          } else {
            final ids = page._hits.map((h) => h.id).toSet();
            if ((page._next != null && reply.hits.isEmpty) ||
                (page._hits.isNotEmpty &&
                    page._hits.last.compare(reply.hits.first) >= 0) ||
                reply.hits.any((h) => !ids.add(h.id))) {
              throw TransportFailure.protocol;
            }
            final space = maxHits - page._hits.length;
            page._hits.addAll(reply.hits.take(space));
            page._next = reply.hits.length > space ? page._next : reply.next;
            page.status = page._hits.isEmpty
                ? PeerStatus.empty
                : PeerStatus.responded;
          }
        } catch (error) {
          if (round != _round) return;
          _fail(page, switch (error) {
            TransportFailure.timeout ||
            TimeoutException() => PeerStatus.timeout,
            TransportFailure.authentication => PeerStatus.authentication,
            TransportFailure.disconnected ||
            TransportFailure.closed => PeerStatus.offline,
            InvalidSearch() => PeerStatus.invalid,
            _ => PeerStatus.unavailable,
          });
        } finally {
          _calls.remove(call);
        }
        if (!searching) _deadline?.cancel();
        changed();
      }
    }

    final workers = min(2, queue.length);
    for (var i = 0; i < workers; i++) {
      unawaited(work());
    }
  }

  List<ResultView> merge(List<LocalSearchResult> rows) => [
    for (final row in rows) ResultView.local(row),
    for (final page in pages)
      for (final hit in page._hits) ResultView.remote(page, hit),
  ]..sort((a, b) => a.compare(b));

  void dispose() {
    network.removeListener(_observe);
    reset();
  }
}
