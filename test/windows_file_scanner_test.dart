import 'dart:async';

import 'package:seekspan/features/indexing/application/indexing_coordinator.dart';
import 'package:seekspan/features/indexing/application/indexing_session.dart';

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/features/indexing/data/windows/windows_file_scanner.dart';
import 'package:seekspan/features/indexing/domain/scan_event.dart';
import 'package:seekspan/features/indexing/domain/scan_summary.dart';
import 'package:seekspan/features/indexing/domain/scanned_file.dart';

typedef _Observation = ({
  List<ScannedFile> files,
  List<ScanIssue> issues,
  ScanSummary summary,
});

void main() {
  group('Windows scanner on temporary NTFS fixtures', () {
    late Directory fixture;
    late Directory root;
    late Directory support;
    late WindowsFileScanner scanner;

    setUp(() {
      fixture = Directory.systemTemp.createTempSync('seekspan-scan-');
      root = Directory('${fixture.path}\\root')..createSync();
      support = Directory('${fixture.path}\\private')..createSync();
      scanner = WindowsFileScanner.forSyntheticFixture(
        fixturePrivatePath: support.path,
      );
    });

    tearDown(() => fixture.deleteSync(recursive: true));

    File file(String relativePath, [List<int> bytes = const []]) {
      final file = File('${root.path}\\$relativePath');
      file.createSync(recursive: true);
      if (bytes.isNotEmpty) file.writeAsBytesSync(bytes);
      return file;
    }

    void populate([int count = 120]) {
      for (var i = 0; i < count; i++) {
        file('f${i.toString().padLeft(3, '0')}.txt');
      }
    }

    Future<_Observation> scan([String? locator]) =>
        _collect(scanner, locator ?? root.path);

    test('application coordinator excludes support, cache and custom database parent', () async {
      final cache = Directory('${root.path}/cache')..createSync();
      final data = Directory('${root.path}/db')..createSync();
      final old = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _FixturePathProvider(
        support.path,
        cache.path,
      );
      try {
        final db = await DatabaseService.open(
          databasePath: '${data.path}/seekspan.db',
        );
        try {
          file('cache/private.txt');
          file('nested/visible.txt');
          final engine = await IndexingCoordinator.forApplication(db);
          await expectLater(
            engine.registerWindows(data.path, 'private'),
            throwsA(IndexOutcome.unauthorized),
          );
          final selected = await engine.registerWindows(root.path, 'synthetic');
          expect(
            (await engine.refresh(selected.id).result).counts?.inserted,
            1,
          );
          expect(
            (await db.select('SELECT relative_path FROM files'))
                .single['relative_path'],
            'nested/visible.txt',
          );
          await engine.dispose();
        } finally {
          await db.close();
        }
      } finally {
        PathProviderPlatform.instance = old;
      }
    });
    test('empty root succeeds with one visited directory', () async {
      final result = await scan();
      expect(result.files, isEmpty);
      expect(result.issues, isEmpty);
      expect(result.summary.status, ScanStatus.complete);
      expect(result.summary.progress.directoriesVisited, 1);
    });

    test(
      'single file reports name, exact bytes and UTC modification time',
      () async {
        final document = file('Report.PDF', [1, 2, 3]);
        final modifiedAt = DateTime.utc(2025, 1, 2, 3, 4, 5, 678);
        document.setLastModifiedSync(modifiedAt);
        final result = await scan(root.path.replaceAll('\\', '/'));
        final item = result.files.single;
        expect(item.name, 'Report.PDF');
        expect(item.extension, 'pdf');
        expect(item.relativePath, 'Report.PDF');
        expect(item.sizeBytes, 3);
        expect(item.modifiedAtEpochMs, modifiedAt.millisecondsSinceEpoch);
        expect(item.mimeType, 'application/pdf');
        expect(item.locator, endsWith(r'\root\Report.PDF'));
        expect(result.summary.status, ScanStatus.complete);
      },
    );

    test(
      'nested names retain Unicode, casing, and distinct locators',
      () async {
        file(r'a\résumé-文.txt');
        file(r'b\résumé-文.txt');
        file(r'b\nested\README');
        file(r'b\nested\data.tar.GZ');
        file('.gitignore');
        final result = await scan();
        final byPath = {
          for (final item in result.files) item.relativePath: item,
        };
        expect(
          byPath.keys,
          unorderedEquals([
            'a/résumé-文.txt',
            'b/résumé-文.txt',
            'b/nested/README',
            'b/nested/data.tar.GZ',
            '.gitignore',
          ]),
        );
        expect(
          byPath['a/résumé-文.txt']!.locator,
          isNot(byPath['b/résumé-文.txt']!.locator),
        );
        expect(byPath['b/nested/README']!.extension, isEmpty);
        expect(byPath['b/nested/README']!.mimeType, isNull);
        expect(byPath['b/nested/data.tar.GZ']!.extension, 'gz');
        expect(byPath['.gitignore']!.extension, isEmpty);
        expect(result.files.every((item) => item.sizeBytes == 0), isTrue);
        expect(result.summary.progress.directoriesVisited, 4);
      },
    );

    test(
      'a real trailing dot survives in metadata and the verbatim locator',
      () async {
        final path = '\\\\?\\${root.path}\\note.txt.';
        final kernel = DynamicLibrary.open('kernel32.dll');
        final createFile = kernel
            .lookupFunction<
              IntPtr Function(
                Pointer<Utf16>,
                Uint32,
                Uint32,
                Pointer<Void>,
                Uint32,
                Uint32,
                IntPtr,
              ),
              int Function(
                Pointer<Utf16>,
                int,
                int,
                Pointer<Void>,
                int,
                int,
                int,
              )
            >('CreateFileW');
        final closeHandle = kernel
            .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
              'CloseHandle',
            );
        final deleteFile = kernel
            .lookupFunction<
              Int32 Function(Pointer<Utf16>),
              int Function(Pointer<Utf16>)
            >('DeleteFileW');
        using((arena) {
          final handle = createFile(
            path.toNativeUtf16(allocator: arena),
            0,
            0,
            nullptr,
            1,
            0,
            0,
          );
          expect(handle, isNot(-1));
          expect(closeHandle(handle), isNonZero);
        });
        try {
          final result = await scan();
          expect(result.files.single.name, 'note.txt.');
          expect(result.files.single.extension, isEmpty);
          expect(result.files.single.locator, endsWith(r'\note.txt.'));
        } finally {
          expect(
            using((arena) => deleteFile(path.toNativeUtf16(allocator: arena))),
            isNonZero,
          );
        }
      },
    );

    test(
      'ordinary files with the Windows hidden attribute are included',
      () async {
        final hidden = file('hidden.txt');
        _command('attrib.exe', ['+h', hidden.path]);
        try {
          expect((await scan()).files.single.name, 'hidden.txt');
        } finally {
          _command('attrib.exe', ['-h', hidden.path]);
        }
      },
    );

    test('an offline entry is skipped without attempting to open it', () async {
      final offline = file('offline.txt');
      _command('attrib.exe', ['+o', offline.path]);
      try {
        final result = await scan();
        expect(result.files, isEmpty);
        expect(result.summary.status, ScanStatus.complete);
        expect(result.summary.progress.filesSkipped, 1);
      } finally {
        _command('attrib.exe', ['-o', offline.path]);
      }
    });

    test('a nonexistent root fails with a structured error', () async {
      final result = await scan('${root.path}\\missing');
      expect(result.files, isEmpty);
      expect(result.summary.status, ScanStatus.rootFailed);
      expect(result.summary.terminalIssue?.kind, ScanIssueKind.disappeared);
    });

    test('a regular file cannot be a root', () async {
      final result = await scan(file('plain.txt').path);
      expect(result.summary.status, ScanStatus.rootFailed);
      expect(result.summary.terminalIssue?.kind, ScanIssueKind.notDirectory);
    });

    test(
      'rejects UNC, DOS device, drive root, ADS and relative traversal',
      () async {
        for (final locator in [
          r'\\server\share',
          r'\\?\C:\synthetic',
          r'\\.\C:',
          r'C:\',
          r'C:relative',
          r'..\root',
          '${root.path}\\..\\private',
          '${root.path}:stream',
        ]) {
          final result = await scan(locator);
          expect(result.summary.status, ScanStatus.rootFailed);
          expect(
            result.summary.terminalIssue?.kind,
            ScanIssueKind.unsupportedRoot,
          );
        }
      },
    );

    test(
      'rejects private roots and skips private directories and hard links',
      () async {
        final protected = Directory('${root.path}\\protected')..createSync();
        final secret = File('${protected.path}\\seekspan.db')..createSync();
        _command('fsutil.exe', [
          'hardlink',
          'create',
          '${root.path}\\alias.txt',
          secret.path,
        ]);
        file('ordinary.txt');
        scanner = WindowsFileScanner.forSyntheticFixture(
          fixturePrivatePath: support.path,
          additionalPrivatePaths: [protected.path],
        );

        final result = await scan();
        expect(result.files.map((item) => item.name), ['ordinary.txt']);
        expect(result.summary.status, ScanStatus.complete);
        expect(result.summary.progress.directoriesSkipped, 1);
        expect(result.summary.progress.filesSkipped, 1);

        final direct = await scan(protected.path.toUpperCase());
        expect(
          direct.summary.terminalIssue?.kind,
          ScanIssueKind.privateStorage,
        );
      },
    );

    test(
      'application factory protects its default database and cache',
      () async {
        final appSupport = Directory('${root.path}\\app-support')..createSync();
        final appCache = Directory('${root.path}\\app-cache')..createSync();
        file(r'app-cache\private.tmp');
        file('visible.txt');
        final oldProvider = PathProviderPlatform.instance;
        PathProviderPlatform.instance = _FixturePathProvider(
          appSupport.path,
          appCache.path,
        );
        try {
          final db = await DatabaseService.open();
          try {
            expect(
              File('${appSupport.path}\\seekspan.db').existsSync(),
              isTrue,
            );
            scanner = await WindowsFileScanner.forApplication();
            final result = await scan();
            expect(result.summary.status, ScanStatus.complete);
            expect(result.files.map((item) => item.name), ['visible.txt']);
            expect(result.summary.progress.directoriesSkipped, 2);
            for (final path in [appSupport.path, appCache.path]) {
              final direct = await scan(path);
              expect(
                direct.summary.terminalIssue?.kind,
                ScanIssueKind.privateStorage,
              );
            }
          } finally {
            await db.close();
          }
        } finally {
          PathProviderPlatform.instance = oldProvider;
        }
      },
    );

    test(
      'application factory fails closed when standard storage is unavailable',
      () async {
        final oldProvider = PathProviderPlatform.instance;
        PathProviderPlatform.instance = _FixturePathProvider(
          support.path,
          null,
        );
        try {
          await expectLater(
            WindowsFileScanner.forApplication(),
            throwsStateError,
          );
        } finally {
          PathProviderPlatform.instance = oldProvider;
        }
      },
    );

    test(
      'fails closed when a configured private directory is missing',
      () async {
        scanner = WindowsFileScanner.forSyntheticFixture(
          fixturePrivatePath: '${support.path}\\missing',
        );
        final result = await scan();
        expect(result.summary.status, ScanStatus.rootFailed);
        expect(
          result.summary.terminalIssue?.kind,
          ScanIssueKind.privateStorageUnavailable,
        );
      },
    );

    test('walks a deep tree with a path beyond MAX_PATH', () async {
      const depth = 90;
      final segments = List.generate(
        depth,
        (i) => 'd${i.toString().padLeft(3, '0')}',
      );
      final relative = [...segments, 'end.txt'].join('\\');
      File('\\\\?\\${root.path}\\$relative').createSync(recursive: true);
      final result = await scan();
      expect(result.files.single.relativePath, relative.replaceAll('\\', '/'));
      expect(result.summary.progress.directoriesVisited, depth + 1);
      expect(result.summary.status, ScanStatus.complete);
    });

    test('excludes directory symlinks to an unauthorized sibling', () async {
      final sibling = Directory('${fixture.path}\\outside')..createSync();
      File('${sibling.path}\\outside.txt').createSync();
      final link = Link('${root.path}\\symlink');
      try {
        link.createSync(sibling.path);
      } on FileSystemException catch (error) {
        if (error.osError?.errorCode == 1314 || error.osError?.errorCode == 5) {
          markTestSkipped(
            'Windows did not grant symlink creation for this fixture.',
          );
          return;
        }
        rethrow;
      }
      try {
        final listed = root.listSync(followLinks: false).single;
        expect(listed, isA<Link>());
        final result = await scan();
        expect(result.files, isEmpty);
        expect(result.summary.progress.directoriesSkipped, 1);
        expect(result.summary.status, ScanStatus.complete);
      } finally {
        link.deleteSync();
      }
    });

    test(
      'excludes junction escapes and cycles and rejects junction ancestry',
      () async {
        final sibling = Directory('${fixture.path}\\root-neighbor')
          ..createSync();
        Directory('${sibling.path}\\sub').createSync();
        File('${sibling.path}\\outside.txt').createSync();
        file('inside.txt');
        final escape = _junction('${root.path}\\escape', sibling.path);
        final loop = _junction('${root.path}\\loop', root.path);
        try {
          final listedLinks = root
              .listSync(followLinks: false)
              .whereType<Link>();
          expect(listedLinks.length, 2);
          final result = await scan();
          expect(result.files.single.name, 'inside.txt');
          expect(result.summary.status, ScanStatus.complete);
          expect(result.summary.progress.directoriesVisited, 1);
          expect(result.summary.progress.directoriesSkipped, 2);
          for (final path in [escape.path, '${escape.path}\\sub']) {
            final direct = await scan(path);
            expect(direct.summary.status, ScanStatus.rootFailed);
            expect(
              direct.summary.terminalIssue?.kind,
              ScanIssueKind.unsafeEntry,
            );
          }
        } finally {
          loop.deleteSync();
          escape.deleteSync();
        }
      },
    );

    test(
      'real NTFS ACL denial marks a subtree incomplete and keeps siblings',
      () async {
        file(r'denied\unreadable.txt');
        file(r'visible\readable.txt');
        final denied = '${root.path}\\denied';
        final sid = RegExp(r'S-1-[0-9-]+')
            .firstMatch(_command('whoami.exe', ['/user', '/fo', 'csv', '/nh']))!
            .group(0)!;
        _command('icacls.exe', [denied, '/deny', '*$sid:(RD)']);
        try {
          final result = await scan();
          expect(result.files.single.relativePath, 'visible/readable.txt');
          expect(result.summary.status, ScanStatus.incomplete);
          expect(result.summary.progress.errors, 1);
          expect(result.issues.single.kind, ScanIssueKind.accessDenied);
          final direct = await scan(denied);
          expect(direct.summary.status, ScanStatus.rootFailed);
          expect(
            direct.summary.terminalIssue?.kind,
            ScanIssueKind.accessDenied,
          );
        } finally {
          _command('icacls.exe', [denied, '/remove:d', '*$sid']);
        }
        Directory(denied).renameSync('${root.path}\\previously-denied');
        root.renameSync('${fixture.path}\\moved');
      },
    );

    test(
      'names disappearing between native enumeration and open are errors',
      () async {
        populate();
        final session = scanner.scan(root.path);
        final issueKinds = <ScanIssueKind>[];
        var deleted = false;
        await for (final batch in session.batches) {
          issueKinds.addAll(batch.issues.map((issue) => issue.kind));
          if (deleted || batch.files.isEmpty) continue;
          final seen = batch.files.map((item) => item.name).toSet();
          for (final entry in root.listSync()) {
            if (!seen.contains(entry.uri.pathSegments.last)) entry.deleteSync();
          }
          deleted = true;
        }
        final summary = await session.summary;
        expect(summary.status, ScanStatus.incomplete);
        expect(issueKinds, isNotEmpty);
        expect(issueKinds, everyElement(ScanIssueKind.disappeared));
        expect(summary.progress.errors, issueKinds.length);
        expect(summary.progress.filesSkipped, issueKinds.length);
      },
    );

    test(
      'a junction substituted for an enumerated directory cannot escape',
      () async {
        populate(80);
        final victim = Directory('${root.path}\\f040-dir')..createSync();
        final sibling = Directory('${fixture.path}\\outside')..createSync();
        File('${sibling.path}\\outside.txt').createSync();
        Link? junction;
        final session = scanner.scan(root.path);
        final issues = <ScanIssue>[];
        try {
          await for (final batch in session.batches) {
            expect(
              batch.files.map((item) => item.name),
              isNot(contains('outside.txt')),
            );
            issues.addAll(batch.issues);
            if (junction == null && batch.files.isNotEmpty) {
              victim.deleteSync();
              junction = _junction(victim.path, sibling.path);
            }
          }
          expect((await session.summary).status, ScanStatus.incomplete);
          expect(issues.single.kind, ScanIssueKind.changed);
        } finally {
          await session.cancel();
          junction?.deleteSync();
        }
      },
    );

    test(
      'paused listener applies backpressure and cancellation releases handles',
      () async {
        populate(320);
        final session = scanner.scan(root.path);
        final received = Completer<void>();
        var batches = 0;
        late StreamSubscription<ScanBatch> subscription;
        subscription = session.batches.listen((batch) {
          batches++;
          expect(batch.files.length, lessThanOrEqualTo(32));
          if (!received.isCompleted) {
            subscription.pause();
            received.complete();
          }
        });
        await received.future;
        try {
          var finished = false;
          unawaited(
            session.summary.then((_) {
              finished = true;
            }),
          );
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(finished, isFalse);
        } finally {
          final result = await session.cancel();
          await subscription.cancel();
          expect(result.status, ScanStatus.cancelled);
          expect(result.progress.filesDiscovered, lessThanOrEqualTo(32));
        }
        expect(batches, 1);
        root.renameSync('${fixture.path}\\moved');
      },
    );

    test('cancelling a stream subscription settles the same summary', () async {
      populate();
      final session = scanner.scan(root.path);
      final first = Completer<void>();
      final subscription = session.batches.listen((_) => first.complete());
      await first.future;
      await subscription.cancel();
      expect((await session.summary).status, ScanStatus.cancelled);
      expect(await session.cancel(), same(await session.summary));
      root.renameSync('${fixture.path}\\moved');
    });

    test(
      'full repeat scans agree with their summaries and release native handles',
      () async {
        populate();
        final first = await scan();
        final moved = root.renameSync('${fixture.path}\\moved');
        moved.renameSync(root.path);
        final second = await scan();
        expect(
          second.files.map((item) => item.locator),
          unorderedEquals(first.files.map((item) => item.locator)),
        );
        for (final observation in [first, second]) {
          expect(observation.summary.status, ScanStatus.complete);
          expect(
            observation.summary.progress.filesDiscovered,
            observation.files.length,
          );
          expect(
            observation.summary.progress.errors,
            observation.issues.length,
          );
          expect(observation.summary.progress.filesSkipped, 0);
        }
      },
    );

    test(
      'one worker can exit while another still owns its native resources',
      () async {
        populate();
        final session = scanner.scan(root.path);
        final cursor = StreamIterator(session.batches);
        try {
          expect(await cursor.moveNext(), isTrue);
          var observed = cursor.current.files.length;
          final other = await scan();
          expect(other.summary.status, ScanStatus.complete);
          while (await cursor.moveNext()) {
            observed += cursor.current.files.length;
          }
          expect((await session.summary).status, ScanStatus.complete);
          expect(observed, other.files.length);
        } finally {
          await cursor.cancel();
        }
        root.renameSync('${fixture.path}\\moved');
      },
    );
  }, skip: !Platform.isWindows);
}

Future<_Observation> _collect(WindowsFileScanner scanner, String root) async {
  final session = scanner.scan(root);
  final files = <ScannedFile>[];
  final issues = <ScanIssue>[];
  await for (final batch in session.batches) {
    files.addAll(batch.files);
    issues.addAll(batch.issues);
  }
  return (files: files, issues: issues, summary: await session.summary);
}

Link _junction(String path, String target) {
  _command('cmd.exe', ['/d', '/c', 'mklink', '/J', path, target]);
  return Link(path);
}

final class _FixturePathProvider extends PathProviderPlatform {
  _FixturePathProvider(this.support, this.cache);

  final String support;
  final String? cache;

  @override
  Future<String?> getApplicationSupportPath() async => support;

  @override
  Future<String?> getApplicationCachePath() async => cache;
}

String _command(String exe, List<String> arguments) {
  final result = Process.runSync(exe, arguments);
  expect(
    result.exitCode,
    0,
    reason: '$exe fixture setup: ${result.stderr}\n${result.stdout}',
  );
  return result.stdout as String;
}
