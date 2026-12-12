import 'dart:async';
import 'dart:io';

import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/core/database/database_exception.dart';
import 'package:seekspan/features/indexing/application/indexing_coordinator.dart';
import 'package:seekspan/features/indexing/application/indexing_session.dart';
import 'package:seekspan/features/indexing/data/indexed_root_repository.dart';
import 'package:seekspan/features/indexing/domain/indexed_root.dart';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/features/indexing/data/android/android_file_scanner.dart';
import 'package:seekspan/features/indexing/data/android/android_storage_access.dart';
import 'package:seekspan/features/indexing/domain/scan_event.dart';
import 'package:seekspan/features/indexing/domain/scan_summary.dart';

const tree = 'content://com.android.externalstorage.documents/tree/fixture';
const scanner = AndroidFileScanner();
const access = AndroidStorageAccess();

Map<String, Object?> page({
  List<Object?> files = const [],
  String? status,
  List<int>? progress,
  Object? terminal,
}) => {
  'files': files,
  'issues': [],
  'progress': progress ?? [files.length, 1, 0, 0, 0],
  'status': status,
  'terminal': terminal,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  void mock(Future<Object?> Function(MethodCall)? handler) =>
      messenger.setMockMethodCallHandler(androidSafChannel, handler);
  tearDown(() => mock(null));

  test(
    'picker, durable read check and owner-scoped release use typed replies',
    () async {
      final calls = <MethodCall>[];
      mock((call) async {
        calls.add(call);
        return {
          'pick': tree,
          'hasRead': true,
          'release': 'retained',
        }[call.method];
      });
      expect(await access.pickTree(owner: 'root-A'), tree);
      expect(await access.hasPersistedRead(tree), isTrue);
      expect(await access.release(tree, owner: 'root-A'), SafRelease.retained);
      expect(calls.map((c) => c.arguments), [
        {'owner': 'root-A'},
        {'tree': tree},
        {'tree': tree, 'owner': 'root-A'},
      ]);
      mock((_) async => null);
      expect(await access.pickTree(owner: 'root-A'), isNull);
    },
  );

  test('coordinator binds a legacy SAF root to its owner and compensates duplicate picks', () async {
    final temp = await Directory.systemTemp.createTemp('seekspan-owner-');
    addTearDown(() => temp.delete(recursive: true));
    final db = await DatabaseService.open(
      databasePath: temp.uri.resolve('seekspan.db').toFilePath(),
    );
    addTearDown(db.close);
    final legacy = await IndexedRootRepository(db).create(
      displayName: 'fixture',
      locator: tree,
      platform: IndexedPlatform.android,
      createdAt: DateTime.utc(2026),
    );
    // Simulate an OS grant held only by a claim absent from the index.
    final owners = <String>{'other'};
    var scannerStarts = 0;
    var busyRelease = false;
    String? pending;
    mock((call) async {
      final owner = (call.arguments as Map)['owner'] as String?;
      switch (call.method) {
        case 'pick':
          pending = owner;
          owners.add(owner!);
          return tree;
        case 'hasRead':
          return owners.contains(owner);
        case 'prepareRemoval':
          pending = owner;
          return true;
        case 'pending':
          return pending == null
              ? null
              : {
                  'tree': tree,
                  'owner': pending,
                  'token': '0' * 64,
                  'kind': 'add',
                };
        case 'settle':
          if (busyRelease) throw PlatformException(code: 'busy');
          if (call.arguments['decision'] != 'keep') owners.remove(pending);
          pending = null;
          return 'retained';
        case 'start':
          scannerStarts++;
          return 's';
        case 'next':
          return page(
            status: 'complete',
            files: [
              {'name': 'x', 'uri': '$tree/document/x'},
            ],
          );
        default:
          throw StateError('unexpected');
      }
    });
    final engine = IndexingCoordinator.forFixture(
      db,
      IndexedPlatform.android,
      scanner,
      (locator, owner) async =>
          owner != null && await access.hasPersistedRead(locator, owner: owner),
      storage: access,
    );
    expect(
      (await engine.refresh(legacy.id).result).outcome,
      IndexOutcome.unauthorized,
    );
    expect(
      (await engine.refresh('absent-registration').result).outcome,
      IndexOutcome.missingRoot,
    );
    expect(scannerStarts, 0);
    final root = (await engine.pickAndroid('Synthetic'))!;
    expect(root.id, legacy.id);
    await expectLater(
      engine.pickAndroid('Duplicate'),
      throwsA(isA<DatabaseException>()),
    );
    busyRelease = true;
    try {
      await engine.pickAndroid('Duplicate while leased');
      fail('Expected retryable compensation');
    } on PendingGrantRelease catch (pending) {
      busyRelease = false;
      expect(await pending.retry(), SafRelease.retained);
    }
    expect(owners, {'other', root.safOwner});
    expect((await engine.refresh(root.id).result).counts?.inserted, 1);
    owners.remove(root.safOwner);
    expect(
      (await engine.refresh(root.id).result).outcome,
      IndexOutcome.unauthorized,
    );
    expect(await db.select('SELECT id FROM files'), hasLength(1));
    expect(scannerStarts, 1);
    expect(await engine.remove(root.id), isTrue);
    expect(owners, {'other'});
  });

  for (final reason in [
    SafAccessError.temporaryGrant,
    SafAccessError.persistenceFailed,
    SafAccessError.accessDenied,
    SafAccessError.busy,
    SafAccessError.unsupportedProvider,
  ]) {
    test('picker returns sanitized ${reason.name}', () async {
      mock(
        (_) async =>
            throw PlatformException(code: reason.name, message: 'private'),
      );
      await expectLater(
        access.pickTree(owner: 'fixture'),
        throwsA(
          isA<SafAccessException>().having((e) => e.reason, 'reason', reason),
        ),
      );
    });
  }

  test('maps duplicate display names, opaque identifiers, Unicode and unknown metadata', () async {
    final files = [
      for (final id in ['x%2Fy', 'other'])
        {
          'name': '雪.TXT',
          'uri': '$tree/document/$id',
          'path': id == 'other' ? null : 'nested/雪.TXT',
          'size': id == 'other' ? 0 : null,
          'modified': id == 'other' ? null : 100,
          'mime': 'text/plain',
        },
    ];
    mock(
      (call) async => call.method == 'start'
          ? 'session'
          : page(files: files, status: 'complete'),
    );
    final session = scanner.scan(tree);
    final batch = await session.batches.single;
    expect(batch.files.map((r) => r.name), ['雪.TXT', '雪.TXT']);
    expect(batch.files.map((r) => r.extension), ['txt', 'txt']);
    expect(batch.files.map((r) => r.sizeBytes), [null, 0]);
    expect(batch.files.map((r) => r.modifiedAtEpochMs), [100, null]);
    expect(batch.files.first.relativePath, 'nested/雪.TXT');
    expect(batch.files.last.relativePath, isNull);
    expect(batch.files.first.locator, '$tree/document/x%2Fy');
    expect(batch.files.first.mimeType, 'text/plain');
    expect((await session.summary).status, ScanStatus.complete);
    expect(await session.cancel(), same(await session.summary));
  });

  test(
    'paused session stops pulling and cancellation waits for cleanup',
    () async {
      final calls = <String>[];
      final cleanup = Completer<void>();
      mock((call) async {
        calls.add(call.method);
        if (call.method == 'start') return 's';
        if (call.method == 'cancel') {
          await cleanup.future;
          return null;
        }
        expect(call.arguments, {'id': 's'});
        return page();
      });
      final s = scanner.scan(tree);
      expect(calls, isEmpty);
      final paused = Completer<void>();
      late StreamSubscription<ScanBatch> sub;
      sub = s.batches.listen((_) {
        sub.pause();
        paused.complete();
      });
      await paused.future;
      await Future<void>.delayed(Duration.zero);
      expect(calls, ['start', 'next']);
      final done = s.cancel();
      final again = s.cancel();
      cleanup.complete();
      expect((await done).status, ScanStatus.cancelled);
      expect(await again, same(await done));
      await sub.cancel();
      expect(calls, ['start', 'next', 'cancel']);
    },
  );

  test('cancel before listen and during pending start', () async {
    final started = Completer<void>(), reply = Completer<String>();
    final calls = <String>[];
    mock((call) async {
      calls.add(call.method);
      if (call.method == 'start') {
        started.complete();
        return reply.future;
      }
      return null;
    });
    final idle = scanner.scan(tree);
    expect((await idle.cancel()).status, ScanStatus.cancelled);
    expect(await idle.batches.toList(), isEmpty);
    final active = scanner.scan(tree);
    final subscription = active.batches.listen((_) {});
    await started.future;
    final stopped = subscription.cancel();
    reply.complete('s');
    await stopped;
    expect((await active.summary).status, ScanStatus.cancelled);
    expect(calls, ['start', 'cancel']);
  });

  test(
    'cancel interrupts outstanding pull and late pages are ignored',
    () async {
      final entered = Completer<void>(), next = Completer<Object?>();
      mock((call) async {
        if (call.method == 'start') return 's';
        if (call.method == 'next') {
          entered.complete();
          return next.future;
        }
        return null;
      });
      final session = scanner.scan(tree);
      final batches = session.batches.toList();
      await entered.future;
      expect((await session.cancel()).status, ScanStatus.cancelled);
      next.complete(page(status: 'complete'));
      expect(await batches, isEmpty);
    },
  );

  test('malformed, oversized and inconsistent pages fail closed and release the native session', () async {
    for (final invalid in [
      page(status: 'complete', progress: [0, 0, 0, 0, 0]),
      page(files: List.filled(33, {})),
      page(status: 'bogus'),
      page(
        files: [
          {'name': 'x', 'uri': 'content://other/tree/x/document/y'},
        ],
      ),
      page(status: 'complete', progress: [1, 1, 0, 0, 0]),
    ]) {
      final calls = <String>[];
      mock((c) async {
        calls.add(c.method);
        return switch (c.method) {
          'start' => 's',
          'next' => invalid,
          _ => null,
        };
      });
      final session = scanner.scan(tree);
      expect(await session.batches.toList(), isEmpty);
      expect((await session.summary).status, ScanStatus.incomplete);
      expect(calls.last, 'cancel');
    }
  });

  test('root diagnostics survive transport without locators', () async {
    mock(
      (c) async => c.method == 'start'
          ? 's'
          : page(
              status: 'rootFailed',
              progress: [0, 0, 0, 0, 1],
              terminal: ['validateRoot', 'accessDenied'],
            ),
    );
    final session = scanner.scan(tree);
    await session.batches.drain<void>();
    expect(
      (await session.summary).terminalIssue?.kind,
      ScanIssueKind.accessDenied,
    );
  });

  test(
    'overlap rejects new start without cancelling the existing session',
    () async {
      var starts = 0;
      final waiting = Completer<void>(), reply = Completer<Object?>();
      mock((c) async {
        if (c.method == 'start') {
          if (++starts > 1) throw PlatformException(code: 'busy');
          return 'active';
        }
        if (c.method == 'next') {
          waiting.complete();
          return reply.future;
        }
        fail('Unexpected control');
      });
      final first = scanner.scan(tree);
      final firstStream = first.batches.toList();
      await waiting.future;
      final other = scanner.scan(tree);
      await other.batches.drain<void>();
      expect((await other.summary).status, ScanStatus.rootFailed);
      reply.complete(page(status: 'complete'));
      await firstStream;
      expect((await first.summary).status, ScanStatus.complete);
    },
  );
}
