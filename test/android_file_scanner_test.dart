import 'dart:async';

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
