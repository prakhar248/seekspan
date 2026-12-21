import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/networking/protocol/diagnostic_http.dart';
import 'package:seekspan/core/networking/protocol/retrieval.dart';
import 'package:seekspan/core/networking/protocol/search_message.dart';
import 'package:seekspan/core/networking/transport/diagnostic_transport.dart';
import 'package:seekspan/features/indexing/application/indexing_coordinator.dart';
import 'package:seekspan/features/indexing/application/indexing_session.dart';
import 'package:seekspan/features/indexing/data/windows/windows_file_scanner.dart';
import 'package:seekspan/features/indexing/domain/indexed_root.dart';
import 'package:seekspan/features/search/application/federated_search_coordinator.dart';
import 'package:seekspan/features/search/data/local_search_repository.dart';
import 'package:seekspan/features/search/data/remote_search_handler.dart';
import 'package:seekspan/features/sharing/application/sharing_service.dart';
import 'package:seekspan/features/sharing/data/sharing_repository.dart';
import 'package:seekspan/features/transfers/application/transfer_coordinator.dart';
import 'package:seekspan/features/transfers/data/transfer_storage.dart';

import 'peer_lab.dart';

// Real worker and TLS, controlled persisted-grant replies in place of JNI.
class _GrantSource extends AndroidStorage {
  _GrantSource(this.store, this.slow);
  final WindowsStorage store;
  final bool slow;
  int checks = 0, reads = 0;
  @override
  Future<void> open(Map<String, Object?> row) => store.open(row);
  @override
  Future<void> interrupt() async {}
  @override
  Future<void> checkRead() async {
    checks++;
    if (reads > 0) throw FileFailure.unavailable;
  }

  @override
  Future<Uint8List> read(int count) async {
    reads++;
    if (slow) await Future<void>.delayed(const Duration(milliseconds: 300));
    return store.read(count);
  }

  @override
  Future<Uint8List> digest() => store.digest();
  @override
  Future<void> close() => store.close();
}

class _Paused extends WindowsStorage {
  _Paused(super.paths, this.entered, this.release);
  final Completer<void> entered, release;
  int reads = 0;
  @override
  Future<Uint8List> read(int count) async {
    final bytes = await super.read(count);
    if (++reads == 2) {
      entered.complete();
      await release.future;
    }
    return bytes;
  }
}

class _Opening extends WindowsStorage {
  _Opening(super.paths, this.opened, this.resume);
  final Completer<void> opened, resume;
  @override
  Future<void> open(Map<String, Object?> observation) async {
    await super.open(observation);
    opened.complete();
    await resume.future;
  }
}

class _ChangedAtEof extends WindowsStorage {
  _ChangedAtEof(super.paths);
  @override
  Future<Uint8List> digest() async {
    await super.digest();
    // Fault injection for a provider reporting a late metadata change.
    throw FileFailure.storage;
  }
}

void main() {
  group('real NTFS and production loopback mTLS', () {
    late PeerLab server, client;
    late Directory dir, input, output, private;
    late IndexingCoordinator index;
    late SharingService sharing;
    late SharingRepository store;
    late IndexedRoot root;
    late TransferCoordinator a, b;
    late TransferStorage Function() source;
    Future<void> grant(Grant g) async {
      final peer = server.policy.peers.single;
      await sharing.setGrant(
        peer,
        root.id,
        g,
        revision: await store.revision(peer),
      );
    }

    Future<ResultView> find(String name) async {
      final reply = await client.transport.search(
        server.endpoint,
        client.policy.trustedPin(server.id)!,
        SearchRequest(name),
        SearchCancellation(),
      );
      return ResultView.remote(
        SourcePage(server.id, 'Fixture'),
        reply.hits.single,
      );
    }

    Future<ResultView> prepare(String name, int n) async {
      await File('${input.path}/$name')
          .writeAsBytes(Uint8List.fromList(List.generate(n, (i) => i % 251)));
      expect(
        (await index.refresh(root.id).result).outcome,
        IndexOutcome.success,
      );
      await grant(Grant.searchAndRetrieve);
      final row = await find(name);
      expect(row.reference, isNotNull);
      return row;
    }

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('seekspan-pull-');
      addTearDown(() => dir.delete(recursive: true));
      input = await Directory('${dir.path}/input').create();
      output = await Directory('${dir.path}/output').create();
      private = await Directory('${dir.path}/private').create();
      server = PeerLab('${private.path}/a.db');
      client = PeerLab('${private.path}/b.db');
      await server.open();
      addTearDown(server.close);
      await client.open();
      addTearDown(client.close);
      final x = client.offer, y = server.offer;
      client.policy.begin(x, y, server.endpoint);
      server.policy.begin(y, x, client.endpoint);
      server.approve();
      client.approve();
      await client.confirm();
      final scanner = WindowsFileScanner.forSyntheticFixture(
        fixturePrivatePath: private.path,
      );
      index = IndexingCoordinator.forFixture(
        server.db,
        IndexedPlatform.windows,
        scanner,
        (path, _) => scanner.canOpenRoot(path),
      );
      addTearDown(index.dispose);
      root = await index.registerWindows(input.path, 'Synthetic');
      store = SharingRepository(server.db);
      sharing = SharingService(store, server.policy, index, () => true);
      addTearDown(sharing.close);
      final search = RemoteSearchHandler(
        sharing,
        LocalSearchRepository(server.db),
      );
      addTearDown(search.clear);
      server.transport.onSearch = search.handle;
      source = () => WindowsStorage([private.path]);
      a = TransferCoordinator(
        () => source(),
        (_, _, _, _, _) => throw UnimplementedError(),
      );
      addTearDown(a.close);
      server.transport.onRetrieve = a.serve(
        server.db,
        search,
        (_) => 'Fixture',
      );
      sharing.onInvalidated = a.invalidateSource;
      index.onAccessInvalidated = a.invalidateSource;
      b = TransferCoordinator(
        () =>
            WindowsStorage([private.path], pickFolder: () async => output.path),
        (_, id, r, c, f) => client.transport.retrieve(
          server.endpoint,
          client.policy.trustedPin(server.id)!,
          id,
          r,
          c,
          f,
        ),
      );
      addTearDown(b.close);
    });
    for (final n in [0, 19, 1048583]) {
      test('verified Unicode download $n bytes', () async {
        const name = '星-🚀.dat';
        final row = await prepare(name, n);
        await b.download(row);
        expect(
          b.sessions.single.phase,
          TransferPhase.completed,
          reason:
              '${b.sessions.single.error} / ${a.sessions.map((s) => (s.phase, s.error, s.bytes))}',
        );
        expect(
          await File('${output.path}/$name').readAsBytes(),
          await File('${input.path}/$name').readAsBytes(),
        );
        expect(a.sessions.single.phase, TransferPhase.sent);
      });
    }
    for (final slow in [false, true]) {
      test(
        'persisted read loss bounds TLS admission, slow read=$slow',
        () async {
          final row = await prepare('loss.dat', 6 * transferChunk);
          final file = _GrantSource(WindowsStorage([private.path]), slow);
          source = () => file;
          await b.download(row);
          expect(file.checks, 2);
          expect(a.sessions.single.failure, TransferFailure.authorizationCheck);
          expect(a.sessions.single.peaks, contains(TransferStep.permission));
          expect(
            a.sessions.single.bytes,
            lessThanOrEqualTo(slow ? 0 : 4 * transferChunk),
          );
          expect(b.sessions.single.phase, isNot(TransferPhase.completed));
          expect(output.listSync(), isEmpty);
        },
      );
    }
    test('same metadata replacement and deletion are denied', () async {
      final row = await prepare('stale.txt', 32);
      final file = File('${input.path}/stale.txt');
      await file.rename('${input.path}/old.txt');
      await file.writeAsBytes(Uint8List(32));
      await file.setLastModified(row.modified!);
      await b.download(row);
      await file.delete();
      await b.download(row);
      expect(
        b.sessions.every((s) => s.phase != TransferPhase.completed),
        isTrue,
      );
      expect(output.listSync(), isEmpty);
    });
    if (const bool.fromEnvironment('SEEKSPAN_LARGE_FIXTURE')) {
      test('bounded 1 GiB synthetic loopback', () async {
        const size = 1024 * 1024 * 1024;
        final src = File('${input.path}/large.dat');
        final handle = await src.open(mode: FileMode.write);
        try {
          await handle.truncate(size);
        } finally {
          await handle.close();
        }
        await index.refresh(root.id).result;
        await grant(Grant.searchAndRetrieve);
        final row = await find('large.dat');
        final phases = <TransferPhase, int>{};
        b.addListener(() {
          final current = b.sessions.first;
          phases.putIfAbsent(
            current.phase,
            () => current.elapsed.inMicroseconds,
          );
        });
        await b.download(row);
        expect(b.sessions.single.phase, TransferPhase.completed);
        expect(await File('${output.path}/large.dat').length(), size);
        // Synthetic measurements only, in microseconds.
        // ignore: avoid_print
        print(phases);
      }, timeout: const Timeout(Duration(minutes: 12)));
    }
    test('post-search hard link to a private path blocks the source', () async {
      final row = await prepare('linked.txt', 32);
      final link = await Process.run('fsutil.exe', [
        'hardlink',
        'create',
        '${private.path}\\alias',
        '${input.path}\\linked.txt',
      ]);
      expect(link.exitCode, 0);
      await b.download(row);
      expect(b.sessions.single.error, FileFailure.unavailable);
      expect(output.listSync(), isEmpty);
    });
    test('substitution of a junction cannot expose the same object', () async {
      final nested = await Directory('${input.path}\\nested').create();
      await File('${nested.path}\\inside.txt').writeAsString('test');
      await index.refresh(root.id).result;
      await grant(Grant.searchAndRetrieve);
      final row = await find('inside');
      final moved = await nested.rename('${private.path}\\moved');
      final link = await Process.run('cmd.exe', [
        '/d',
        '/c',
        'mklink',
        '/J',
        nested.absolute.path.replaceAll('/', '\\'),
        moved.absolute.path.replaceAll('/', '\\'),
      ]);
      expect(link.exitCode, 0);
      try {
        await b.download(row);
        expect(b.sessions.single.error, FileFailure.unavailable);
        expect(output.listSync(), isEmpty);
      } finally {
        await Link(nested.path).delete();
      }
    });
    test(
      'source refresh invalidates an old result even with an unchanged locator',
      () async {
        final old = await prepare('stable.txt', 42);
        await index.refresh(root.id).result;
        final fresh = await find('stable');
        expect(old.id, fresh.id);
        await b.download(old);
        expect(b.sessions.single.error, FileFailure.unavailable);
        await b.download(fresh);
        expect(b.sessions.first.phase, TransferPhase.completed);
      },
    );
    test(
      'a fresh pairing cannot use forged IDs or cross-root references',
      () async {
        final old = await prepare('item.txt', 12);
        final other = await Directory('${dir.path}\\other').create();
        await File('${other.path}\\item.txt').writeAsString('other');
        final second = await index.registerWindows(other.path, 'Second');
        await index.refresh(second.id).result;
        final another = (await LocalSearchRepository(
          server.db,
        ).search('item', rootId: second.id)).results.single;
        final current = await find('item');
        for (final id in ['0' * 32, another.fileId]) {
          final uuid = requestId();
          await expectLater(
            client.transport.retrieve(
              server.endpoint,
              client.policy.trustedPin(server.id)!,
              uuid,
              FileRequest(id, current.reference!),
              SearchCancellation(),
              FileReceiver(uuid, old.size!, (_) async => fail('data')),
            ),
            throwsA(FileFailure.unavailable),
          );
        }
        expect(a.sessions, isEmpty);
      },
    );
    test(
      'waiting for source admission, concurrent request and withdrawal',
      () async {
        final row = await prepare('before.bin', transferChunk);
        final opened = Completer<void>(), resume = Completer<void>();
        source = () => _Opening([private.path], opened, resume);
        final request = b.download(row);
        try {
          await opened.future.timeout(const Duration(seconds: 6));
          await b.download(row);
          expect(b.sessions, hasLength(1));
          final second = requestId();
          await expectLater(
            client.transport.retrieve(
              server.endpoint,
              client.policy.trustedPin(server.id)!,
              second,
              FileRequest(row.id, row.reference!),
              SearchCancellation(),
              FileReceiver(second, row.size!, (_) async => fail('busy')),
            ),
            throwsA(FileFailure.unavailable),
          );
          await grant(Grant.none);
          await grant(Grant.searchAndRetrieve);
        } finally {
          resume.complete();
        }
        await request;
        expect(a.sessions.single.bytes, 0);
        expect(b.sessions.single.bytes, 0);
        expect(b.sessions.single.phase, isNot(TransferPhase.completed));
        expect(output.listSync(), isEmpty);
      },
    );
    test(
      'stalled native read expires over TLS without permitting a writer',
      () async {
        final row = await prepare('stall.bin', transferChunk * 3);
        final entered = Completer<void>(), release = Completer<void>();
        source = () => _Paused([private.path], entered, release);
        final op = b.download(row);
        try {
          await entered.future.timeout(const Duration(seconds: 6));
          final original = File('${input.path}/stall.bin');
          await expectLater(
            original.open(mode: FileMode.append),
            throwsA(isA<FileSystemException>()),
          );
          await expectLater(
            original.rename('${input.path}/moved'),
            throwsA(isA<FileSystemException>()),
          );
          await op.timeout(const Duration(seconds: 22));
          expect(b.sessions.single.phase, isNot(TransferPhase.completed));
          expect(output.listSync(), isEmpty);
        } finally {
          release.complete();
        }
        for (var i = 0; i < 100 && a.sessions.single.active; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect([
          a.sessions.single.failure,
          b.sessions.single.failure,
        ], contains(TransferFailure.timeout));
      },
      timeout: const Timeout(Duration(seconds: 40)),
    );
    test(
      'late mutation signal withholds the digest even after the final byte',
      () async {
        final row = await prepare('changed.bin', transferChunk);
        source = () => _ChangedAtEof([private.path]);
        await b.download(row);
        expect(a.sessions.single.bytes, row.size);
        expect(a.sessions.single.phase, TransferPhase.failed);
        expect(a.sessions.single.failure, TransferFailure.sourceRead);
        expect(b.sessions.single.phase, isNot(TransferPhase.completed));
        expect(output.listSync(), isEmpty);
      },
    );
    test('existing destination survives failed commit', () async {
      final row = await prepare('existing.txt', 42);
      final old = await File('${output.path}/existing.txt')
          .writeAsString('keep');
      await b.download(row);
      expect(b.sessions.single.phase, TransferPhase.failed);
      expect(b.sessions.single.failure, TransferFailure.publication);
      expect(await old.readAsString(), 'keep');
      expect(output.listSync(), hasLength(1));
    });
    test(
      'a system without provider ancestry support offers search only',
      () async {
        await prepare('indexed.txt', 32);
        final limited = RemoteSearchHandler(
          sharing,
          LocalSearchRepository(server.db),
          allowRetrieval: false,
        );
        addTearDown(limited.clear);
        server.transport.onSearch = limited.handle;
        server.transport.onRetrieve = null;
        expect((await find('indexed')).reference, isNull);
      },
    );
    test('search only and replaced publication fence old references', () async {
      final row = await prepare('note.txt', 18);
      await grant(Grant.search);
      expect((await find('note')).reference, isNull);
      await b.download(row);
      expect(b.sessions.first.error, FileFailure.unavailable);
      await grant(Grant.searchAndRetrieve);
      await b.download(row);
      expect(b.sessions.first.error, FileFailure.unavailable);
      expect(a.sessions, isEmpty);
      expect(output.listSync(), isEmpty);
    });
    for (final action in [
      'withdraw and regrant',
      'revoke',
      'disable',
      'sender cancel',
      'receiver cancel',
      'remove root',
      'refresh',
      'receiver shutdown',
    ]) {
      test(
        '$action during pending second read admits no second chunk',
        () async {
          final row = await prepare('race.bin', transferChunk * 4);
          final entered = Completer<void>(), release = Completer<void>();
          source = () => _Paused([private.path], entered, release);
          final op = b.download(row);
          try {
            await entered.future.timeout(const Duration(seconds: 6));
            switch (action) {
              case 'withdraw and regrant':
                await grant(Grant.none);
                await grant(Grant.searchAndRetrieve);
              case 'revoke':
                await server.policy.revoke(client.id);
              case 'disable':
                await server.transport.close();
              case 'sender cancel':
                a.cancel(a.sessions.single);
              case 'receiver cancel':
                b.cancel(b.sessions.single);
                await op;
                await Future<void>.delayed(const Duration(milliseconds: 100));
              case 'refresh':
                await index.refresh(root.id).result;
              case 'receiver shutdown':
                await client.transport.close();
                await op;
              case 'remove root':
                await index.remove(root.id);
            }
          } finally {
            release.complete();
          }
          await op;
          for (var i = 0; i < 100 && a.sessions.single.active; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          expect(a.sessions.single.bytes, transferChunk);
          if ([
            'refresh',
            'remove root',
            'withdraw and regrant',
          ].contains(action)) {
            expect(
              a.sessions.single.failure,
              TransferFailure.policyInvalidated,
            );
          }
          if (action == 'disable') {
            expect(a.sessions.single.failure, TransferFailure.shutdown);
          }
          if (action == 'receiver shutdown') {
            expect(b.sessions.single.failure, TransferFailure.shutdown);
          }
          expect(b.sessions.single.phase, isNot(TransferPhase.completed));
          expect(output.listSync(), isEmpty);
        },
      );
    }
  }, skip: !Platform.isWindows);
  test('production-only strict file request', () {
    final r = FileRequest('a' * 32, 'b' * 32);
    final wire = DiagnosticHttp.fileRequest(requestId(), r);
    final header = String.fromCharCodes(wire);
    for (final length in [70, 72, 99999]) {
      final changed = header.replaceFirst(
        'Content-Length: 71',
        'Content-Length: $length',
      );
      expect(
        () =>
            DiagnosticHttp.request(production: true)
                .add(Uint8List.fromList(changed.codeUnits)),
        throwsA(isA<ProtocolFailure>()),
      );
    }
    expect(
      () => DiagnosticHttp.request().add(wire),
      throwsA(ProtocolFailure.invalid),
    );
    expect(
      (DiagnosticHttp.request(production: true)..add(wire)).retrieval!.encode(),
      r.encode(),
    );
    expect(
      () => FileRequest('C:/escape', 'b' * 32),
      throwsA(FileFailure.framing),
    );
  });
}
