// Run with flutter test tool/benchmark_federated_search_test.dart -r expanded.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/networking/protocol/search_message.dart';
import 'package:seekspan/core/networking/transport/diagnostic_transport.dart';
import 'package:seekspan/features/indexing/application/indexing_coordinator.dart';
import 'package:seekspan/features/indexing/data/android/android_file_scanner.dart';
import 'package:seekspan/features/indexing/data/indexed_root_repository.dart';
import 'package:seekspan/features/indexing/domain/indexed_root.dart';
import 'package:seekspan/features/search/data/local_search_repository.dart';
import 'package:seekspan/features/search/data/remote_search_handler.dart';
import 'package:seekspan/features/sharing/application/sharing_service.dart';
import 'package:seekspan/features/sharing/data/sharing_repository.dart';

import '../test/peer/peer_lab.dart';

String stats(List<int> times) {
  times.sort();
  return '${(times[9] + times[10]) ~/ 2}/${times[18]}/${times.last}';
}

void main() {
  for (final count in [1000, 10000, 100000]) {
    test('loopback $count', () async {
      final temp = await Directory.systemTemp.createTemp('seekspan-federated-');
      addTearDown(() => temp.delete(recursive: true));
      final server = PeerLab('${temp.path}/server.db'),
          client = PeerLab('${temp.path}/client.db');
      await server.open();
      addTearDown(server.close);
      await client.open();
      addTearDown(client.close);
      final a = server.offer, b = client.offer;
      server.policy.begin(a, b, client.endpoint);
      client.policy.begin(b, a, server.endpoint);
      server.approve();
      client.approve();
      await client.confirm();
      final db = server.db, repo = LocalSearchRepository(db);
      final root = await IndexedRootRepository(db).create(
        displayName: 'test',
        locator: 'test',
        platform: IndexedPlatform.windows,
        createdAt: DateTime.now(),
      );
      await db.execute(
        "INSERT INTO index_runs(id,root_id,status) VALUES('fixture',?,'running')",
        [root.id],
      );
      for (var i = 0; i < count; i += 500) {
        await db.executeBatch(
          "INSERT INTO staged_files(run_id,locator,name,extension,size_bytes) VALUES('fixture',?,?,'txt',100)",
          [
            for (var j = i; j < i + 500; j++)
              ['f$j', 'span-page-${j.toString().padLeft(6, '0')}.txt'],
          ],
        );
      }
      await db.publishIndex('fixture', count);
      final engine = IndexingCoordinator.forFixture(
        db,
        IndexedPlatform.windows,
        const AndroidFileScanner(),
        (_, _) async => true,
      );
      addTearDown(engine.dispose);
      final store = SharingRepository(db);
      final sharing = SharingService(store, server.policy, engine, () => true);
      addTearDown(sharing.close);
      final peer = server.policy.peers.single;
      await sharing.setGrant(
        peer,
        root.id,
        Grant.search,
        revision: await store.revision(peer),
      );
      final handler = RemoteSearchHandler(sharing, repo);
      addTearDown(handler.clear);
      server.transport.onSearch = handler.handle;
      final pin = client.policy.trustedPin(server.id)!;
      for (final (index, term) in [
        'span-page-000001.txt',
        'span-page',
        '-page-00',
        'absent',
      ].indexed) {
        final local = <int>[], total = <int>[];
        var size = 0;
        for (var n = 0; n < 20; n++) {
          final watch = Stopwatch()..start();
          final page = await repo.search(term, limit: 20);
          local.add(watch.elapsedMicroseconds);
          watch.reset();
          final reply = await client.transport.search(
            server.endpoint,
            pin,
            SearchRequest(term),
            SearchCancellation(),
          );
          total.add(watch.elapsedMicroseconds);
          expect(reply.available, isTrue);
          expect(
            reply.hits.map((h) => h.id),
            page.results.map((r) => r.fileId),
          );
          size = utf8.encode(reply.encode()).length;
          // Stay inside the production inbound budget.
          await Future<void>.delayed(const Duration(milliseconds: 105));
        }
        // ignore: avoid_print
        print(
          'rows=$count case=$index n=20 localUs=${stats(local)} freshUs=${stats(total)} bytes=$size',
        );
      }
    }, timeout: const Timeout(Duration(minutes: 3)));
  }
}
