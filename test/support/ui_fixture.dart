import 'package:seekspan/app/services/app_services.dart';
import 'package:seekspan/features/indexing/application/indexing_session.dart';
import 'package:seekspan/features/indexing/domain/folder_summary.dart';
import 'package:seekspan/features/indexing/domain/indexed_root.dart';
import 'package:seekspan/features/indexing/presentation/index_controller.dart';
import 'package:seekspan/features/search/domain/search_page.dart';
import 'package:seekspan/features/search/presentation/filename_search_controller.dart';

final fixtureFolder = FolderSummary(
  'one',
  'Fixture',
  1,
  DateTime.utc(2026, 1, 2),
  IndexOutcome.success,
);
const hit = LocalSearchResult(
  fileId: 'file',
  rootId: 'one',
  name: 'Note.txt',
  extension: 'txt',
  sizeBytes: null,
  modifiedAt: null,
  rootStatus: IndexedRootStatus.indexed,
  match: FilenameMatch.prefix,
);

AppServices uiFixture({
  List<FolderSummary> initial = const [],
  Future<FolderSummary?> Function()? pick,
  IndexSession Function(String)? start,
  Future<bool> Function(String)? remove,
  Future<FolderSummary> Function(String)? read,
  PageLookup? lookup,
}) {
  final search = FilenameSearchController(
    lookup ??
        (scope, cursor, id) async =>
            SearchPage(initial.isEmpty ? [] : [hit], null, id),
  );
  return AppServices(
    IndexController(
      initial: initial,
      lookup: (_) async => null,
      pick: pick ?? () async => null,
      start: start ?? (_) => throw StateError('unexpected scan'),
      unregister: remove ?? (_) async => true,
      read: read ?? (_) async => fixtureFolder,
      changed: search.indexChanged,
    ),
    search,
    () async {},
  );
}
