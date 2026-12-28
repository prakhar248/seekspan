import 'dart:async';
import 'dart:convert';
import 'dart:math';

import '../../../core/filename.dart';
import '../../../core/networking/protocol/retrieval.dart';
import '../../../core/networking/protocol/search_message.dart';
import '../../../core/networking/transport/diagnostic_transport.dart';
import '../../sharing/application/sharing_service.dart';
import '../domain/search_page.dart';
import 'local_search_repository.dart';

/// A single-use v1 keyset. Never hold a socket, grant or TLS context here.
final class _Continuation {
  _Continuation(
    Allowed access,
    SearchRequest request,
    this.after,
    this.expires,
    this.ocrRevision,
  ) : peer = access.deviceId,
      relationship = access.relationship,
      roots = access.rootIds,
      revision = access.revision,
      query = request.text,
      extension = request.extension,
      limit = request.limit;

  final String peer, relationship, query;
  final String? extension;
  final int limit, revision;
  final int? ocrRevision;
  final Set<String> roots;
  final SearchCursor after;
  final Duration expires;

  bool accepts(Allowed access, SearchRequest request, Duration now) =>
      now < expires &&
      access.deviceId == peer &&
      access.relationship == relationship &&
      revision == access.revision &&
      roots.length == access.rootIds.length &&
      roots.containsAll(access.rootIds) &&
      query == request.text &&
      extension == request.extension &&
      (ocrRevision != null) == request.imageText &&
      limit == request.limit;
}

final class RemoteSearchHandler {
  RemoteSearchHandler(
    this.sharing,
    this.repository, {
    this.allowRetrieval = true,
  });
  final bool allowRetrieval;
  final SharingService sharing;
  final LocalSearchRepository repository;
  // Short-lived references prevent an old locator-stable ID from silently
  // selecting a replacement after a refresh. They never grant access.
  final _offers =
      <
        String,
        ({
          String peer,
          String relationship,
          String file,
          String root,
          int revision,
          Duration until,
        })
      >{};
  String _token() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  bool matches(Allowed access, FileRequest request) {
    final entry = _offers[request.reference];
    return entry != null &&
        entry.peer == access.deviceId &&
        entry.relationship == access.relationship &&
        entry.file == request.file &&
        access.rootIds.contains(entry.root) &&
        entry.revision == access.revision &&
        _clock.elapsed < entry.until;
  }

  final _pages = <String, _Continuation>{};
  final _clock = Stopwatch()..start();
  final _random = Random.secure();
  Timer? _sweep;
  static const lifetime = Duration(minutes: 2);

  void clear() {
    _sweep?.cancel();
    _sweep = null;
    _pages.clear();
    _offers.clear();
  }

  void _save(String key, _Continuation page) {
    final own = _pages.keys.where((k) => _pages[k]!.peer == page.peer);
    if (own.length >= 4) _pages.remove(own.first);
    if (_pages.length >= 32) _pages.remove(_pages.keys.first);
    _pages[key] = page;
    _sweep ??= Timer.periodic(const Duration(seconds: 10), (_) {
      _pages.removeWhere((_, p) => p.expires <= _clock.elapsed);
      if (_pages.isEmpty) {
        _sweep?.cancel();
        _sweep = null;
      }
    });
  }

  Future<void> handle(
    AuthenticatedPeer connection,
    SearchRequest request,
    void Function() Function(SearchReply) prepare,
  ) async {
    void deny() => prepare(const SearchReply.unavailable())();
    try {
      final access = await sharing.authorize(
        connection,
        Capability.searchMetadata,
      );
      if (access is! Allowed) return deny();
      final key = request.cursor;
      final saved = _pages[key];
      if (key != null) {
        if (saved == null || !saved.accepts(access, request, _clock.elapsed)) {
          return deny();
        }
        _pages.remove(key);
      }
      Future<int> revision() async =>
          (await repository.database.select(
                'SELECT revision FROM ocr_settings',
              )).single['revision']
              as int;
      final ocrRevision = request.imageText ? await revision() : null;
      if (saved != null && saved.ocrRevision != ocrRevision) return deny();
      final page = await repository.searchScopedPage(
        access,
        request.text,
        extension: request.extension,
        limit: request.limit,
        after: saved?.after,
        imageText: request.imageText,
      );
      if (page == null || !access.current) return deny();

      final hits = <SearchHit>[];
      // Reserve the envelope, commas and a possible 32-digit continuation.
      var remaining = SearchReply.maxBytes - 40;
      for (final row in page.results) {
        final hit = SearchHit(
          row.fileId,
          row.name,
          row.sizeBytes,
          row.modifiedAt?.millisecondsSinceEpoch,
          request,
          snippet: row.snippet,
          reference:
              allowRetrieval &&
                  row.canRetrieve &&
                  row.sizeBytes! <= maxFileBytes
              ? _token()
              : null,
        );
        if (hit.match != row.match || hit.extension != row.extension) {
          return deny();
        }
        remaining -= utf8.encode(jsonEncode(hit)).length + 1;
        if (remaining < 0) break;
        hits.add(hit);
      }
      String? next;
      if (page.next != null || hits.length < page.results.length) {
        if (hits.isEmpty) return deny();
        next = List.generate(
          16,
          (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
        final last = hits.last;
        final after = SearchCursor(
          (
            text: foldName(request.text.trim()),
            extension: normalizeExtension(request.extension),
            rootId: null,
          ),
          last.match,
          last.folded,
          last.id,
        );
        _save(
          next,
          _Continuation(
            access,
            request,
            after,
            _clock.elapsed + lifetime,
            ocrRevision,
          ),
        );
      }
      final submit = prepare(SearchReply(hits, next));
      // All serialization precedes the last durable and live checks. Neither
      // the epoch fence nor the socket admission yields to the event loop.
      if ((ocrRevision != null && await revision() != ocrRevision) ||
          !await access.revalidate() ||
          !access.current) {
        _pages.remove(next);
        return deny();
      }
      submit();
      for (var i = 0; i < hits.length; i++) {
        final hit = hits[i];
        if (hit.reference case final ref?) {
          if (_offers.length >= 2048) _offers.remove(_offers.keys.first);
          _offers[ref] = (
            peer: access.deviceId,
            relationship: access.relationship,
            file: hit.id,
            root: page.results[i].rootId,
            revision: access.revision,
            until: _clock.elapsed + const Duration(minutes: 10),
          );
        }
      }
    } catch (_) {
      if (connection.live) deny();
    }
  }
}
