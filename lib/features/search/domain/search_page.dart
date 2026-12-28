import '../../indexing/domain/indexed_root.dart';

import '../../../core/filename.dart';
export '../../../core/filename.dart' show FilenameMatch;

/// Published metadata on this device. Root status is the stored observation.
final class LocalSearchResult {
  const LocalSearchResult({
    required this.fileId,
    required this.rootId,
    required this.name,
    required this.extension,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.rootStatus,
    required this.match,
    this.canRetrieve = false,
    this.snippet,
  });

  final String fileId;
  final bool canRetrieve;
  final String? snippet;
  final String rootId;
  final String name;
  final String extension;
  final int? sizeBytes;
  final DateTime? modifiedAt;
  final IndexedRootStatus rootStatus;
  final FilenameMatch match;
}

typedef SearchScope = ({String text, String? rootId, String? extension});

/// In-process continuation, bound to a normalized query and its filters.
final class SearchCursor {
  const SearchCursor(this.scope, this.match, this.foldedName, this.fileId);
  final SearchScope scope;
  final FilenameMatch match;
  final String foldedName;
  final String fileId;
}

final class SearchPage {
  const SearchPage(this.results, this.next, this.requestId);
  final List<LocalSearchResult> results;
  final SearchCursor? next;
  final int requestId;
}
