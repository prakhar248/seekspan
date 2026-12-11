// A separate flutter_tester process exits without running Dart cleanup.
// See docs/TESTING.md for the two invocations and expected exit codes.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/core/database/database_exception.dart';
import 'package:seekspan/features/indexing/data/index_run_repository.dart';
import 'package:seekspan/features/indexing/data/indexed_root_repository.dart';
import 'package:seekspan/features/indexing/domain/indexed_root.dart';
import 'package:seekspan/features/indexing/domain/scanned_file.dart';

void main() {
  test('abrupt process exit with a committed staging batch', () async {
    const name = String.fromEnvironment('INDEX_CRASH_FIXTURE');
    expect(name, matches(r'^seekspan-crash-[a-f0-9]{32}$'));
    final dir = Directory('${Directory.systemTemp.path}/$name');
    final path = dir.uri.resolve('seekspan.db').toFilePath();
    final ready = File.fromUri(dir.uri.resolve('owner-ready'));
    final checked = File.fromUri(dir.uri.resolve('contender-checked'));
    if (const bool.fromEnvironment('INDEX_CRASH_CONTEND')) {
      expect(await ready.exists(), isTrue);
      await expectLater(
        DatabaseService.open(databasePath: path),
        throwsA(
          isA<DatabaseException>().having(
            (e) => (e.sqliteCode ?? 0) & 255,
            'SQLite BUSY or LOCKED',
            isIn([5, 6]),
          ),
        ),
      );
      await checked.create();
      return;
    }
    const verify = bool.fromEnvironment('INDEX_CRASH_VERIFY');
    if (verify) {
      expect(File(path).existsSync(), isTrue);
      final db = await DatabaseService.open(databasePath: path);
      try {
        expect(
          (await db.select('SELECT id,name,indexed_at FROM files')).single,
          {'id': 'published', 'name': 'previous', 'indexed_at': 42},
        );
        expect(
          (await db.select('SELECT last_indexed_at FROM indexed_roots'))
              .single['last_indexed_at'],
          42,
        );
        expect(
          (await db.select('SELECT status FROM index_runs')).single['status'],
          'interrupted',
        );
        expect(await db.select('SELECT * FROM staged_files'), isEmpty);
      } finally {
        await db.close();
      }
      await dir.delete(recursive: true);
      return;
    }
    expect(dir.existsSync(), isFalse);
    dir.createSync();
    final db = await DatabaseService.open(databasePath: path);
    final roots = IndexedRootRepository(db);
    final root = await roots.create(
      displayName: 'synthetic',
      locator: 'fixture',
      platform: IndexedPlatform.windows,
      createdAt: DateTime.utc(2026),
    );
    await roots.update(
      id: root.id,
      displayName: root.displayName,
      status: IndexedRootStatus.indexed,
      lastIndexedAt: DateTime.fromMillisecondsSinceEpoch(42, isUtc: true),
    );
    await db.execute(
      "INSERT INTO files(id,root_id,name,locator,extension,indexed_at) VALUES('published',?,'previous','previous','',42)",
      [root.id],
    );
    final runs = IndexRunRepository(db);
    await runs.begin('abandoned', root.id);
    await runs.stage('abandoned', [
      const ScannedFile(
        name: 'unpublished',
        extension: '',
        locator: 'fixture-new',
      ),
    ]);
    if (const bool.fromEnvironment('INDEX_CRASH_HOLD')) {
      await ready.create();
      final deadline = DateTime.now().add(const Duration(minutes: 2));
      while (!await checked.exists() && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(await checked.exists(), isTrue);
      expect(
        (await db.select('SELECT status FROM index_runs')).single['status'],
        'running',
      );
      expect(
        (await db.select('SELECT locator FROM staged_files')).single['locator'],
        'fixture-new',
      );
      await File.fromUri(dir.uri.resolve('owner-verified')).create();
    }
    // Deliberately bypass DB close, session cancellation and test tearDown.
    exit(73);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
