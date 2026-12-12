// Development target. Launch only against the synthetic tree prepared by the host.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:seekspan/features/search/data/local_search_repository.dart';
import 'package:path_provider/path_provider.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/core/database/database_exception.dart';
import 'package:seekspan/features/indexing/application/indexing_coordinator.dart';
import 'package:seekspan/features/indexing/application/indexing_session.dart';
import 'package:seekspan/features/indexing/data/android/android_storage_access.dart';
import 'package:seekspan/features/indexing/data/indexed_file_repository.dart';

const _tree = String.fromEnvironment('INDEX_FIXTURE_TREE');
void _require(bool ok) {
  if (!ok) throw StateError('Fixture verification failed');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final status = ValueNotifier('Opening the synthetic SAF fixture');
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: ValueListenableBuilder(
          valueListenable: status,
          builder: (_, text, _) => Text(text),
        ),
      ),
    ),
  );
  void report(String message) {
    status.value = message;
    debugPrint('INDEX_FIXTURE $message');
  }

  final cache = await getTemporaryDirectory();
  final dir = await cache.createTemp('seekspan-index-smoke-');
  final path = '${dir.path}/seekspan.db';
  DatabaseService? current;
  try {
    _require(
      RegExp(
        r'^content://com\.android\.externalstorage\.documents/tree/primary%3ADocuments%2FSeekspanIndexFixture[0-9]+$',
      ).hasMatch(_tree),
    );
    var db = current = await DatabaseService.open(databasePath: path);
    var engine = await IndexingCoordinator.forApplication(db);
    final root = await engine.pickAndroid(
      'Synthetic fixture',
      initialTree: _tree,
    );
    if (root == null) {
      report('Picker cancelled');
      return;
    }
    if (root.locator != _tree) {
      await engine.remove(root.id);
      report('Wrong tree selected');
      return;
    }
    // Park a native scanner session on this tree while the duplicate picker
    // attempts to compensate its freshly acquired claim. No rows are pulled.
    final nativeSession = await androidSafChannel.invokeMethod<String>(
      'start',
      {'tree': _tree},
    );
    _require(nativeSession != null);
    PendingGrantRelease? deferred;
    try {
      report('Select the same fixture again for the duplicate registration');
      final unexpected = await engine.pickAndroid(
        'Duplicate fixture',
        initialTree: _tree,
      );
      if (unexpected != null) await engine.remove(unexpected.id);
    } on PendingGrantRelease catch (error) {
      deferred = error;
    } finally {
      await androidSafChannel.invokeMethod<void>('cancel', {
        'id': nativeSession,
      });
    }
    _require(deferred != null && await deferred.retry() == SafRelease.retained);
    _require(
      await const AndroidStorageAccess().hasPersistedRead(
        _tree,
        owner: root.safOwner,
      ),
    );

    // Exercise admission on the real owner isolate. Launch all 64 reads and
    // the refresh before yielding to a worker reply.
    final reads = Future.wait([
      for (var i = 0; i < 64; i++) db.select('SELECT 1'),
    ]);
    final overflow = db
        .select('SELECT 1')
        .then(
          (_) => false,
          onError: (Object e) =>
              e is DatabaseException &&
              e.kind == DatabaseError.busy &&
              e.sqliteCode == null,
        );
    final refresh = engine.refresh(root.id);
    _require(await overflow);
    await reads;
    final first = await refresh.result;
    _require(
      first.counts == (inserted: 3, updated: 0, removed: 0, unchanged: 0),
    );
    Future<List<Map<String, Object?>>> snapshot(DatabaseService d) => d.select(
      'SELECT id,locator,name,size_bytes,indexed_at FROM files ORDER BY name',
    );
    final before = await snapshot(db);
    Future<List<String>> searchNames() async => (await LocalSearchRepository(
      db,
    ).search('.TXT', rootId: root.id)).results.map((r) => r.name).toList();
    _require(
      (await searchNames()).join(',') == 'keep.txt,remove.txt,z-old.txt',
    );
    _require(
      before[0]['name'] == 'keep.txt' && before[1]['name'] == 'remove.txt',
    );
    await engine.dispose();
    await db.close();
    db = current = await DatabaseService.open(databasePath: path);
    _require((await IndexedFileRepository(db).count()) == 3);
    final reopened = await snapshot(db);
    _require(
      (await searchNames()).join(',') == 'keep.txt,remove.txt,z-old.txt',
    );
    final plan = await db.select(
      'EXPLAIN QUERY PLAN SELECT id FROM files WHERE folded >= ? AND folded < ? ORDER BY folded,id LIMIT 51',
      ['keep', 'keep0'],
    );
    _require(
      plan.any(
        (row) => row['detail'].toString().contains('files_by_search_name'),
      ),
    );
    report(
      'Filename B-tree selected on SQLite ${db.capabilities.sqliteVersion}',
    );
    _require(
      reopened[0]['id'] == before[0]['id'] &&
          reopened[1]['id'] == before[1]['id'],
    );
    engine = await IndexingCoordinator.forApplication(db);
    report('Initial and reopen passed. Waiting for fixture changes');
    final ready = File('${cache.path}/seekspan-index-fixture-ready');
    final deadline = DateTime.now().add(const Duration(minutes: 5));
    while (!await ready.exists() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    _require(await ready.exists());
    await ready.delete();
    final mixed = await engine.refresh(root.id).result;
    _require(
      mixed.counts == (inserted: 2, updated: 1, removed: 2, unchanged: 0),
    );
    final after = await snapshot(db);
    _require(
      (await searchNames()).join(',') == 'added.txt,keep.txt,z-renamed.txt',
    );
    _require(after[1]['id'] == before[0]['id'] && after[1]['size_bytes'] == 3);
    // Release this fixture's own claim between scans, even if another owner retains OS read.
    final release = await const AndroidStorageAccess().release(
      root.locator,
      owner: root.safOwner!,
    );
    // This disposable package began with zero claims on the fresh fixture.
    _require(
      release == SafRelease.released &&
          !await const AndroidStorageAccess().hasPersistedRead(_tree),
    );
    final denied = await engine.refresh(root.id).result;
    _require(denied.outcome == IndexOutcome.unauthorized);
    _require((await snapshot(db)).toString() == after.toString());
    _require(
      (await searchNames()).join(',') == 'added.txt,keep.txt,z-renamed.txt',
    );
    await engine.remove(root.id);
    _require((await searchNames()).isEmpty);
    await engine.dispose();
    report(
      'PASS queue admission, deferred claim cleanup, mixed refresh, stable ID, permission loss and preserved index',
    );
  } catch (_) {
    report('FAIL fixture or platform check');
  } finally {
    await current?.close();
    await dir.delete(recursive: true);
  }
}
