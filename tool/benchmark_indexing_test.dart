// Run explicitly with flutter test tool/benchmark_indexing_test.dart -r expanded.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/features/indexing/application/indexing_coordinator.dart';
import 'package:seekspan/features/indexing/application/indexing_session.dart';
import 'package:seekspan/features/indexing/data/index_run_repository.dart';
import 'package:seekspan/features/indexing/data/indexed_file_repository.dart';
import 'package:seekspan/features/indexing/data/windows/windows_file_scanner.dart';
import 'package:seekspan/features/indexing/domain/indexed_root.dart';
import 'package:seekspan/features/indexing/domain/scanned_file.dart';

void _reportStorage(String path, String boundary, int count) {
  String length(String suffix) {
    final file = File('$path$suffix');
    return file.existsSync() ? file.lengthSync().toString() : 'absent';
  }

  // ignore: avoid_print
  print(
    'STORAGE n=$count boundary=$boundary db=${length('')} wal=${length('-wal')} shm=${length('-shm')}',
  );
}

class _TimedRuns extends IndexRunRepository {
  _TimedRuns(super.database);
  final staging = Stopwatch();
  @override
  Future<void> stage(String id, List<ScannedFile> files) async {
    staging.start();
    try {
      await super.stage(id, files);
    } finally {
      staging.stop();
    }
  }
}

void main() {
  const sizes = String.fromEnvironment(
    'INDEX_SIZES',
    defaultValue: '1000,10000,100000',
  );
  for (final count in sizes.split(',').map(int.parse)) {
    test(
      'Windows native index $count files',
      () async {
        expect(count, greaterThanOrEqualTo(3));
        final temp = Directory.systemTemp.createTempSync(
          'seekspan-index-bench-',
        );
        addTearDown(() => temp.deleteSync(recursive: true));
        final root = Directory('${temp.path}/tree')..createSync();
        final support = Directory('${root.path}/private')..createSync();
        final path = '${support.path}/seekspan.db';
        File fixture(int i) =>
            File('${root.path}/g${i ~/ 10000}/b${i ~/ 100}/file_$i.txt');
        for (var i = 0; i < count; i++) {
          final file = fixture(i);
          if (i % 100 == 0) file.parent.createSync(recursive: true);
          file.createSync();
        }
        final db = await DatabaseService.open(databasePath: path);
        addTearDown(db.close);
        final scanner = WindowsFileScanner.forSyntheticFixture(
          fixturePrivatePath: support.path,
        );
        final runs = _TimedRuns(db);
        final engine = IndexingCoordinator.forFixture(
          db,
          IndexedPlatform.windows,
          scanner,
          (path, _) => scanner.canOpenRoot(path),
          runs: runs,
        );
        final registered = await engine.registerWindows(
          root.path,
          'Synthetic benchmark',
        );
        final files = IndexedFileRepository(db);
        Future<void> sample(String mode, IndexCounts expected) async {
          runs.staging.reset();

          final timer = Stopwatch()..start();
          final session = engine.refresh(registered.id);
          var stagedBytes = 0;
          int bytes() => support.listSync().whereType<File>().fold(
            0,
            (n, f) => n + f.lengthSync(),
          );
          session.progress.addListener(() {
            if (session.progress.value.phase == IndexPhase.checkingAccess) {
              stagedBytes = bytes();
            }
          });
          final result = await session.result;
          timer.stop();
          expect(result.outcome, IndexOutcome.success);
          expect(result.counts, expected);
          _reportStorage(path, mode, count);
          expect(await files.count(rootId: registered.id), count);
          // One metadata-only storage sample at the end of staging; includes WAL.
          // ignore: avoid_print
          print(
            'INDEX $mode n=$count total_us=${timer.elapsedMicroseconds} stage_us=${runs.staging.elapsedMicroseconds} '
            'publish_us=${result.publicationDuration!.inMicroseconds} files/s=${(count * 1000000 / timer.elapsedMicroseconds).round()} '
            'staged_disk=$stagedBytes published_disk=${bytes()} sqlite=${db.capabilities.sqliteVersion}',
          );
        }

        await sample('initial', (
          inserted: count,
          updated: 0,
          removed: 0,
          unchanged: 0,
        ));
        await sample('unchanged', (
          inserted: 0,
          updated: 0,
          removed: 0,
          unchanged: count,
        ));
        fixture(0).deleteSync();
        fixture(1).writeAsBytesSync([1, 2, 3]);
        File('${root.path}/replacement.txt').createSync();
        await sample('mixed', (
          inserted: 1,
          updated: 1,
          removed: 1,
          unchanged: count - 2,
        ));
        final cancelled = engine.refresh(registered.id);
        cancelled.progress.addListener(() {
          if (cancelled.progress.value.staged > 0) cancelled.cancel();
        });
        expect((await cancelled.result).outcome, IndexOutcome.cancelled);
        await engine.dispose();
        _reportStorage(path, 'before_close', count);
        await db.close();
        _reportStorage(path, 'after_close', count);
        final reopened = await DatabaseService.open(databasePath: path);
        addTearDown(reopened.close);
        expect(await IndexedFileRepository(reopened).count(), count);
        expect(
          (await reopened.select(
            'SELECT count(*) AS n FROM files WHERE size_bytes=3',
          )).single['n'],
          1,
        );
      },
      skip: !Platform.isWindows,
      timeout: const Timeout(Duration(minutes: 45)),
    );
  }
}
