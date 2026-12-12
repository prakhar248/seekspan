import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/features/indexing/application/indexing_coordinator.dart';
import 'package:seekspan/features/indexing/application/indexing_session.dart';
import 'package:seekspan/features/indexing/data/windows/windows_file_scanner.dart';
import 'package:seekspan/features/indexing/domain/indexed_root.dart';
import 'package:seekspan/features/search/data/local_search_repository.dart';

void main() {
  test('native NTFS publication, restart and mixed refresh', () async {
    final temp = await Directory.systemTemp.createTemp(
      'seekspan-native-search-',
    );
    addTearDown(() => temp.delete(recursive: true));
    final tree = Directory('${temp.path}/tree')..createSync();
    final private = Directory('${temp.path}/private')..createSync();
    File file(String name) => File('${tree.path}/$name');
    for (final name in ['rename.txt', 'remove.txt', 'keep.txt']) {
      file(name).createSync();
    }
    final path = '${private.path}/index.db';
    final scanner = WindowsFileScanner.forSyntheticFixture(
      fixturePrivatePath: private.path,
    );
    IndexingCoordinator coordinator(DatabaseService db) =>
        IndexingCoordinator.forFixture(
          db,
          IndexedPlatform.windows,
          scanner,
          (path, _) => scanner.canOpenRoot(path),
        );
    var db = await DatabaseService.open(databasePath: path);
    addTearDown(db.close);
    var engine = coordinator(db);
    addTearDown(engine.dispose);
    final root = await engine.registerWindows(tree.path, 'Fixture');
    expect(
      (await engine.refresh(root.id).result).outcome,
      IndexOutcome.success,
    );
    var search = LocalSearchRepository(db);
    final before = (await search.search('.txt')).results;
    expect(before.map((r) => r.name), ['keep.txt', 'remove.txt', 'rename.txt']);
    await engine.dispose();
    await db.close();
    db = await DatabaseService.open(databasePath: path);
    addTearDown(db.close);
    engine = coordinator(db);
    addTearDown(engine.dispose);
    search = LocalSearchRepository(db);
    expect(
      (await search.search('.txt')).results.map((r) => r.fileId),
      before.map((r) => r.fileId),
    );
    file('rename.txt').renameSync(file('renamed.txt').path);
    file('remove.txt').deleteSync();
    file('keep.txt').writeAsBytesSync([1, 2, 3]);
    file('added.txt').createSync();
    expect(
      (await engine.refresh(root.id).result).outcome,
      IndexOutcome.success,
    );
    final after = (await search.search('TXT', rootId: root.id)).results;
    expect(after.map((r) => r.name), ['added.txt', 'keep.txt', 'renamed.txt']);
    expect(after[1].fileId, before.first.fileId);
    expect(after[1].sizeBytes, 3);
  }, skip: !Platform.isWindows);
}
