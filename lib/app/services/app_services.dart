import 'dart:io';

import 'package:flutter/services.dart';

import '../../features/ocr/application/ocr_controller.dart';
import '../../features/ocr/data/image_source.dart';
import '../../features/ocr/data/ocr_repository.dart';
import '../../features/ocr/data/tesseract.dart';

import '../../features/transfers/application/transfer_coordinator.dart';
import '../../features/transfers/data/transfer_storage.dart';

import '../../core/database/database_service.dart';
import '../../core/security/credentials/platform_store.dart';
import '../../core/security/identity/identity.dart';
import '../../features/devices/application/devices_controller.dart';
import '../../features/devices/data/peer_registry.dart';
import '../../features/indexing/application/indexing_coordinator.dart';
import '../../features/indexing/application/indexing_session.dart';
import '../../features/indexing/data/index_run_repository.dart';
import '../../features/indexing/data/indexed_root_repository.dart';
import '../../features/indexing/domain/folder_summary.dart';
import '../../features/indexing/domain/indexed_root.dart';
import '../../features/indexing/presentation/index_controller.dart';
import '../../features/search/data/local_search_repository.dart';
import '../../features/search/data/remote_search_handler.dart';
import '../../features/search/presentation/filename_search_controller.dart';
import '../../features/sharing/application/sharing_service.dart';
import '../../features/sharing/data/sharing_repository.dart';
import 'introduction_preference.dart';

class AppServices {
  AppServices(this.index, this.search, this._shutdown, {PeerRegistry? registry})
    : identity = DeviceIdentityService(
        const PlatformStore(),
        mayCreate: registry?.mayCreateIdentity,
      ) {
    if (registry != null) _devices = DevicesController(registry, identity);
  }
  IntroductionPreference? pendingIntroduction;
  TransferCoordinator? transfers;
  OcrController? ocr;
  SharingService? _sharing;
  SharingService? get sharing => _sharing;
  DevicesController? _devices;
  DevicesController? get devices => _devices;
  final DeviceIdentityService identity;
  final IndexController index;
  final FilenameSearchController search;
  final Future<void> Function() _shutdown;
  Future<void>? _closing;

  static const _windows = MethodChannel('com.seekspan.seekspan/folders');

  static Future<AppServices> open({
    String? databasePath,
    Future<IndexingCoordinator> Function(DatabaseService)? createCoordinator,
    Future<String?> Function()? pickWindows,
  }) async {
    final db = await DatabaseService.open(databasePath: databasePath);
    IndexingCoordinator? coordinator;
    try {
      final engine = coordinator =
          await (createCoordinator ?? IndexingCoordinator.forApplication)(db);
      final roots = IndexedRootRepository(db);
      final repository = LocalSearchRepository(db);
      Future<FolderSummary> check(
        ({IndexedRoot root, FolderSummary summary}) row,
      ) async => await engine.hasAccess(row.root)
          ? row.summary
          : row.summary.withOutcome(IndexOutcome.unauthorized);
      Future<List<FolderSummary>> loadFolders() async {
        final folders = <FolderSummary>[];
        while (true) {
          final page = await roots.summaries(afterId: folders.lastOrNull?.id);
          if (page.isEmpty) return folders;
          for (final row in page) {
            folders.add(await check(row));
          }
        }
      }

      final folders = await loadFolders();
      PendingGrantRelease? pending;
      if (engine.platform == IndexedPlatform.android) {
        try {
          await engine.reconcile();
        } on PendingGrantRelease catch (failure) {
          pending = failure;
        }
      }
      final search = FilenameSearchController(
        (scope, after, id) => repository.search(
          scope.text,
          extension: scope.extension,
          rootId: scope.rootId,
          after: after,
          requestId: id,
        ),
      );
      late final IndexController index;
      index = IndexController(
        pending: pending,
        reload: loadFolders,
        initial: folders,
        android: engine.platform == IndexedPlatform.android,
        lookup: IndexRunRepository(db).lookup,
        pick: () async {
          final IndexedRoot? root;
          if (engine.platform == IndexedPlatform.android) {
            root = await engine.pickAndroid(null);
          } else {
            final path =
                await (pickWindows?.call() ??
                    _windows.invokeMethod<String>('pick'));
            if (path == null) return null;
            root = await engine.registerWindows(path, path.split(r'\').last);
          }
          return root == null ? null : FolderSummary.registered(root);
        },
        start: engine.refresh,
        unregister: (id) =>
            engine.remove(id, onRemoved: () => index.removed(id)),
        read: (id) async => check((await roots.summaries(onlyId: id)).single),
        changed: search.indexChanged,
      );
      final services = AppServices(index, search, () async {
        try {
          await engine.dispose();
        } finally {
          await db.close();
        }
      }, registry: PeerRegistry(db));
      if (databasePath == null) {
        final intro = IntroductionPreference();
        if (!await intro.completed()) services.pendingIntroduction = intro;
      }
      final devices = services.devices!;
      await devices.initialize();
      services._sharing = SharingService(
        SharingRepository(db),
        devices.policy,
        engine,
        () => devices.enabled,
      );
      // Do not advertise files or accept pulls on Android versions without
      // the public provider ancestry check. Index and search still work.
      final supported = await AndroidStorage.supported();
      devices.searchHandler = RemoteSearchHandler(
        services.sharing!,
        repository,
        allowRetrieval: supported,
      );
      search.attach(devices);
      if (!supported) return services;
      final transfers = services.transfers = TransferCoordinator(
        () => platformStorage(
          engine.platform == IndexedPlatform.windows
              ? engine.protectedPaths
              : const [],
        ),
        devices.fetchFile,
      );
      devices.retrievalHandler = transfers.serve(
        db,
        devices.searchHandler!,
        (id) => devices.searchPeers[id] ?? 'Paired device',
      );
      services.sharing!.onInvalidated = transfers.invalidateSource;
      engine.onAccessInvalidated = transfers.invalidateSource;
      final ocr = services.ocr = OcrController(
        OcrRepository(db),
        Tesseract.new,
        verifiedImages(
          () => Platform.isAndroid
              ? AndroidStorage(images: true)
              : WindowsStorage(engine.protectedPaths),
        ),
        engine.imageAccess,
        changed: search.imageTextChanged,
        invalidate: services.sharing!.invalidateImageAccess,
      );
      index.addListener(() => ocr.indexing(index.busy || index.needsRelease));
      ocr.indexing(index.needsRelease);
      return services;
    } catch (_) {
      try {
        await coordinator?.dispose();
      } finally {
        await db.close();
      }
      rethrow;
    }
  }

  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    final ocrDone = ocr?.close();
    search.dispose();
    index.dispose();
    try {
      final transfersDone = transfers?.close();
      final draining = sharing?.close();
      await devices?.close();
      await draining;
      await transfersDone;
    } finally {
      await ocrDone;
      await identity.close();
      await _shutdown();
    }
  }
}
