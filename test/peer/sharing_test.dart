import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/database/database_exception.dart';
import 'package:seekspan/core/networking/protocol/diagnostic_http.dart';
import 'package:seekspan/core/networking/transport/diagnostic_transport.dart';
import 'package:seekspan/features/devices/data/peer_registry.dart';
import 'package:seekspan/features/indexing/application/indexing_coordinator.dart';
import 'package:seekspan/features/indexing/data/android/android_file_scanner.dart';
import 'package:seekspan/features/indexing/data/indexed_root_repository.dart';
import 'package:seekspan/features/indexing/data/windows/windows_file_scanner.dart';
import 'package:seekspan/features/indexing/domain/indexed_root.dart';
import 'package:seekspan/features/search/data/local_search_repository.dart';
import 'package:seekspan/features/sharing/application/sharing_service.dart';
import 'package:seekspan/features/sharing/data/sharing_repository.dart';

import 'package:seekspan/core/networking/protocol/search_message.dart';
import 'package:seekspan/features/search/data/remote_search_handler.dart';

import 'package:seekspan/features/ocr/data/ocr_repository.dart';

import 'peer_lab.dart';

class _LostReply extends SharingRepository {
  _LostReply(super.database);
  int writes = 0;
  @override
  Future<void> write(
    TrustedPeer peer,
    String? id,
    Grant grant,
    int revision,
  ) async {
    writes++;
    await super.write(peer, id, grant, revision);
    throw StateError('discarded reply');
  }
}

void main() {
  late Directory temp;
  late PeerLab owner, caller;
  late SharingService sharing;
  late SharingRepository store;
  late IndexedRootRepository roots;
  late LocalSearchRepository search;
  late IndexingCoordinator engine;
  late IndexedRoot parent, child;
  late Future<bool> Function(String, String?) probe;
  late bool enabled;
  TrustedPeer peer() => owner.policy.peers.firstWhere((p) => p.id == caller.id);

  Future<PeerLab> create(String label) async {
    final lab = PeerLab('${temp.path}/$label.db');
    await lab.open();
    addTearDown(lab.close);
    return lab;
  }

  void begin(PeerLab client) {
    final a = client.offer, b = owner.offer;
    client.policy.begin(a, b, owner.endpoint);
    owner.policy.begin(b, a, client.endpoint);
  }

  Future<void> pair(PeerLab client) async {
    begin(client);
    owner.approve();
    client.approve();
    await client.confirm();
  }

  Future<IndexedRoot> root(
    String path, {
    IndexedPlatform platform = IndexedPlatform.windows,
    String? claim,
  }) async {
    final row = await roots.create(
      displayName: 'Fixture',
      locator: path,
      platform: platform,
      createdAt: DateTime.now(),
      safOwner: claim,
    );
    return (await roots.update(
      id: row.id,
      displayName: 'Fixture',
      status: IndexedRootStatus.indexed,
      lastIndexedAt: DateTime.now(),
    ))!;
  }

  void configure({
    IndexedPlatform platform = IndexedPlatform.windows,
    SharingRepository? repository,
  }) {
    roots = IndexedRootRepository(owner.db);
    search = LocalSearchRepository(owner.db);
    store = repository ?? SharingRepository(owner.db);
    engine = IndexingCoordinator.forFixture(
      owner.db,
      platform,
      const AndroidFileScanner(),
      (path, claim) => probe(path, claim),
    );
    addTearDown(engine.dispose);
    sharing = SharingService(store, owner.policy, engine, () => enabled);
    addTearDown(sharing.close);
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('seekspan-grants-');
    addTearDown(() => temp.delete(recursive: true));
    owner = await create('owner');
    caller = await create('caller');
    enabled = true;
    probe = (_, _) async => true;
    configure();
    parent = await root('top');
    child = await root('top/child');
  });

  Future<void> save(IndexedRoot r, Grant grant) async {
    final p = peer();
    await sharing.setGrant(p, r.id, grant, revision: await store.revision(p));
  }

  Future<void> insert(IndexedRoot r, String name, {String? locator}) async {
    await owner.db.execute(
      '''
      INSERT INTO files(root_id,name,locator,extension,indexed_at)
      VALUES(?,?,?,'txt',1)
    ''',
      [r.id, name, locator ?? name],
    );
  }

  // Capture failures locally. The real transport deliberately swallows errors
  // on its server path, and never puts these assertions on the wire.
  Future<void> inside(
    Future<void> Function(AuthenticatedPeer) body, {
    PeerLab? client,
    bool disconnect = false,
  }) async {
    final checked = Completer<void>();
    owner.transport.inspectInboundPing = (conn) async {
      try {
        await body(conn);
        checked.complete();
      } catch (e, st) {
        checked.completeError(e, st);
      }
    };
    try {
      final ping = (client ?? caller).ping(owner);
      await Future.wait([
        checked.future.timeout(const Duration(seconds: 5)),
        if (disconnect)
          expectLater(ping, throwsA(isA<TransportFailure>()))
        else
          ping.then<void>((_) {}),
      ]);
    } finally {
      owner.transport.inspectInboundPing = null;
    }
  }

  group('production search over fresh loopback mTLS', () {
    late RemoteSearchHandler handler;
    Future<SearchReply> ask({
      String query = 'note',
      bool images = false,
      String? cursor,
      String? ext,
      int limit = 1,
      PeerLab? from,
      SearchCancellation? token,
    }) {
      final client = from ?? caller;
      return client.transport.search(
        owner.endpoint,
        client.policy.trustedPin(owner.id)!,
        SearchRequest(
          query,
          limit: limit,
          cursor: cursor,
          extension: ext,
          imageText: images,
        ),
        token ?? SearchCancellation(),
      );
    }

    setUp(() async {
      await pair(caller);
      handler = RemoteSearchHandler(sharing, search);
      addTearDown(handler.clear);
      owner.transport.onSearch = handler.handle;
      await insert(child, 'note.txt');
      await insert(child, 'a-note.txt');
      await insert(parent, 'note2.txt', locator: 'content://fixture/secret');
      await insert(parent, 'z-note.txt', locator: r'C:\private\file');
    });

    test(
      'zero grants, filter and missing storage have no private fallback',
      () async {
        expect((await ask()).encode(), '["not_available"]');
        await save(parent, Grant.search);
        expect((await ask(ext: 'pdf')).hits, isEmpty);
        final first = await ask(ext: '.TXT');
        expect(first.hits.single.name, 'note2.txt');
        expect(first.hits.single.size, isNull);
        expect(first.hits.single.modifiedMs, isNull);
        expect(first.encode(), isNot(contains('content:')));
        expect(first.encode(), isNot(contains(parent.id)));
        final last = await ask(ext: '.TXT', cursor: first.next);
        expect(last.hits.single.name, 'z-note.txt');
        expect(last.encode(), isNot(contains('private')));
        expect(last.next, isNull);
        probe = (_, _) async => false;
        expect((await ask()).available, isFalse);
        expect((await search.search('note')).results, hasLength(4));
      },
    );

    test(
      'continuations cannot cross caller, text, filter, page size or replay',
      () async {
        await save(parent, Grant.search);
        final other = await create('other');
        await pair(other);
        final second = owner.policy.peers.firstWhere((p) => p.id == other.id);
        await sharing.setGrant(
          second,
          parent.id,
          Grant.search,
          revision: await store.revision(second),
        );
        final next = (await ask()).next!;
        expect((await ask(cursor: next, from: other)).available, isFalse);
        expect((await ask(cursor: next, query: 'n')).available, isFalse);
        expect((await ask(cursor: next, ext: 'txt')).available, isFalse);
        expect((await ask(cursor: next, limit: 2)).available, isFalse);
        expect((await ask(cursor: '0' * 32)).available, isFalse);
        expect((await ask(cursor: next)).hits.single.name, 'z-note.txt');
        expect((await ask(cursor: next)).available, isFalse);
      },
    );

    test('image snippets need explicit protocol and per-relationship consent', () async {
      final ocr = OcrRepository(owner.db);
      await ocr.enable(true);
      for (final r in [child, parent]) {
        await ocr.enroll(r.id);
        for (final name in ['a.jpg', 'b.jpg']) {
          await owner.db.execute(
            """INSERT INTO files(root_id,name,locator,extension,indexed_at,size_bytes,modified_at,object_evidence)
            VALUES(?,?,?,'jpg',1,42,3,'synthetic')""",
            [r.id, name, 'private-$name'],
          );
          final job = (await ocr.claim())!;
          await ocr.finish(
            job,
            result: (
              text:
                  'Operating Systems ${r == child ? 'DENIED' : 'Schedule'} ${'x' * 400}',
              confidence: 90,
            ),
          );
        }
      }
      await save(parent, Grant.searchAndRetrieve);
      await save(child, Grant.search);
      Future<SearchReply> images({String? cursor}) => ask(
        query: 'Operating Systems',
        images: true,
        ext: 'jpg',
        cursor: cursor,
      );
      expect((await images()).hits, isEmpty);
      await save(parent, Grant.searchImages);
      expect((await ask(query: 'Operating Systems')).hits, isEmpty);
      final first = await images();
      expect(
        first.hits.single.snippet,
        startsWith('Operating Systems Schedule'),
      );
      expect(first.hits.single.snippet!.runes.length, lessThanOrEqualTo(160));
      expect(first.hits.single.reference, isNull);
      expect(first.encode(), isNot(contains('private-')));
      expect(first.encode(), isNot(contains('DENIED')));
      expect((await images(cursor: first.next)).hits.single.name, 'b.jpg');
      final key = (await images()).next!;
      await save(parent, Grant.searchImagesAndRetrieve);
      expect((await images(cursor: key)).available, isFalse);
      expect((await images()).hits.single.reference, isNotNull);
      probe = (_, _) async => false;
      expect((await images()).available, isFalse);
      probe = (_, _) async => true;
      await ocr.remove(parent.id);
      expect((await images()).hits, isEmpty);
      expect(
        (await store.read(peer(), rootId: parent.id)).rows.single.grant,
        Grant.searchAndRetrieve,
      );
    });

    test('publication and identical regrant invalidate keysets', () async {
      await save(parent, Grant.search);
      var next = (await ask()).next!;
      await owner.db.execute(
        'UPDATE indexed_roots SET last_indexed_at=last_indexed_at+1 WHERE id=?',
        [parent.id],
      );
      expect((await ask(cursor: next)).available, isFalse);
      next = (await ask()).next!;
      await save(parent, Grant.none);
      await save(parent, Grant.search);
      expect((await ask(cursor: next)).available, isFalse);
    });

    test(
      'byte truncation keeps a gapless keyset and evicts old sessions',
      () async {
        await save(parent, Grant.search);
        for (var i = 0; i < 12; i++) {
          await insert(parent, '💠' * 220 + '$i.txt');
        }
        Future<SearchReply> page([String? cursor]) =>
            ask(query: '💠', cursor: cursor, limit: 20);
        final old = (await page()).next!;
        for (var i = 0; i < 4; i++) {
          await page();
        }
        expect((await page(old)).available, isFalse);
        final ids = <String>{};
        SearchReply reply = await page();
        expect(reply.next, isNotNull);
        while (true) {
          for (final hit in reply.hits) {
            expect(ids.add(hit.id), isTrue);
          }
          if (reply.next == null) break;
          reply = await page(reply.next);
        }
        expect(ids, hasLength(12));
      },
    );

    test(
      'literal unicode request cannot be redirected to a private exact name',
      () async {
        await save(parent, Grant.search);
        await insert(parent, 'a%_🚀.txt');
        await insert(child, '%_🚀.txt');
        final result = await ask(query: '%_🚀');
        expect(result.hits.single.name, 'a%_🚀.txt');
        expect(result.next, isNull);
      },
    );

    test('path-shaped provider metadata fails closed', () async {
      await save(parent, Grant.search);
      await insert(parent, 'content://secret/test.txt');
      expect((await ask(query: 'secret')).available, isFalse);
    });

    for (final change in [
      'withdraw',
      'regrant',
      'revision',
      'remove',
      'disable',
      'revoke',
      'access',
    ]) {
      test(
        '$change after encoding and before admission releases no rows',
        () async {
          await save(parent, Grant.search);
          var encoded = false;
          final entered = Completer<void>(), release = Completer<void>();
          owner.transport.onSearch = (connection, request, prepare) =>
              handler.handle(connection, request, (reply) {
                final submit = prepare(reply);
                if (reply.hits.isNotEmpty) encoded = true;
                return submit;
              });
          probe = (_, _) async {
            if (!encoded) return true;
            entered.complete();
            await release.future;
            return change != 'access';
          };
          final response = ask();
          final checked = change == 'revoke'
              ? expectLater(response, throwsA(isA<TransportFailure>()))
              : expectLater(
                  response.then((r) => r.encode()),
                  completion('["not_available"]'),
                );
          await entered.future.timeout(const Duration(seconds: 2));
          try {
            switch (change) {
              case 'withdraw':
                await save(parent, Grant.none);
              case 'regrant':
                await save(parent, Grant.none);
                await save(parent, Grant.search);
              case 'revision':
                await owner.db.execute(
                  'UPDATE sharing_state SET revision=revision+1',
                );
              case 'remove':
                await engine.remove(parent.id);
              case 'disable':
                enabled = false;
              case 'revoke':
                await owner.policy.revoke(caller.id);
            }
          } finally {
            release.complete();
          }
          await checked;
        },
      );
    }

    test('client cancellation disconnects a live query', () async {
      final call = SearchCancellation();
      await save(parent, Grant.search);
      final entered = Completer<void>(), release = Completer<void>();
      probe = (_, _) async {
        if (!entered.isCompleted) entered.complete();
        await release.future;
        return true;
      };
      final checked = expectLater(
        ask(token: call),
        throwsA(isA<TransportFailure>()),
      );
      await entered.future;
      call.cancel();
      await checked;
      release.complete();
      expect(caller.transport.outgoing, 0);
    });

    test('wrong device at an endpoint never sees a query', () async {
      final other = await create('wrong');
      final a = caller.offer, b = other.offer;
      caller.policy.begin(a, b, other.endpoint);
      other.policy.begin(b, a, caller.endpoint);
      other.approve();
      caller.approve();
      await caller.confirm();
      var heard = false;
      other.transport.onSearch = (_, _, _) async {
        heard = true;
      };
      await expectLater(
        caller.transport.search(
          other.endpoint,
          caller.policy.trustedPin(owner.id)!,
          SearchRequest('note'),
          SearchCancellation(),
        ),
        throwsA(isA<TransportFailure>()),
      );
      expect(heard, isFalse);
    });
  });

  Future<AccessDecision> scope(AuthenticatedPeer c, {String? id}) =>
      sharing.authorize(c, Capability.searchMetadata, rootId: id);

  Future<AccessDecision> retrieve(AuthenticatedPeer c, [String? id]) =>
      sharing.authorize(c, Capability.retrieveFile, rootId: id);

  for (final stop in ['none', 'withdraw', 'timeout']) {
    test('transfer meets back-to-back search checks, stop=$stop', () async {
      await pair(caller);
      await save(parent, Grant.searchAndRetrieve);
      await inside((c) async {
        final grant = await retrieve(c, parent.id) as Allowed;
        final first = Completer<void>(), second = Completer<void>();
        final release = Completer<void>(), finish = Completer<void>();
        var probes = 0;
        probe = (_, _) async {
          switch (++probes) {
            case 1:
              first.complete();
              await release.future;
            case 2:
              second.complete();
              await finish.future;
          }
          return true;
        };
        // The search handler immediately revalidates before its scoped SQL.
        final query = scope(c)
            .then((access) => (access as Allowed).revalidate());
        await first.future;
        final transfer = grant.revalidate();
        release.complete();
        try {
          await second.future.timeout(const Duration(seconds: 1));
          if (stop == 'withdraw') await save(parent, Grant.none);
          if (stop == 'timeout') expect(await transfer, isFalse);
        } finally {
          finish.complete();
        }
        expect(await query, stop != 'withdraw');
        expect(await transfer, stop == 'none');
        expect(probes, stop == 'none' ? 3 : 2);
      });
    });
  }

  for (final withdraw in [false, true]) {
    test(
      'transfer rechecks during a short search probe, withdraw=$withdraw',
      () async {
        await pair(caller);
        await save(parent, Grant.searchAndRetrieve);
        await inside((c) async {
          final grant = await retrieve(c, parent.id) as Allowed;
          final entered = Completer<void>(), release = Completer<void>();
          var probes = 0;
          probe = (_, _) async {
            if (++probes == 1) {
              entered.complete();
              await release.future;
            }
            return true;
          };
          final searchCheck = scope(c);
          await entered.future;
          final transferCheck = grant.revalidate();
          try {
            if (withdraw) await save(parent, Grant.none);
          } finally {
            release.complete();
          }
          await searchCheck;
          expect(await transferCheck, !withdraw);
          expect(probes, withdraw ? 1 : 2);
        });
      },
    );
  }

  test(
    'unknown and approved pending identities cannot mint a trusted request',
    () async {
      final candidate = TrustedPeer(
        caller.cert.bundle,
        owner.id,
        owner.offer.attempt,
        caller.offer.attempt,
        DateTime.now(),
      );
      expect(sharing.canConfigure(candidate), isFalse);
      begin(caller);
      owner.approve();
      caller.approve();
      expect(sharing.canConfigure(candidate), isFalse);
      await expectLater(
        sharing.setGrant(candidate, parent.id, Grant.search, revision: 0),
        throwsA(SharingIssue.untrusted),
      );
      await expectLater(
        caller.transport.send(owner.endpoint, caller.policy.attempt!.pin),
        throwsA(TransportFailure.authentication),
      );
    },
  );

  test(
    'pairing, new roots, and empty scopes grant nothing in either direction',
    () async {
      await pair(caller);
      await insert(parent, 'match');
      final page = await sharing.list(peer());
      expect(page.total, 0);
      expect(page.folders.map((f) => f.grant), everyElement(Grant.none));
      await inside((c) async {
        final denied = await scope(c);
        expect((denied as Denied).remoteCode, 'not_available');
        expect(await search.searchScoped(denied, 'match'), isEmpty);
        expect(await retrieve(c, parent.id), isA<Denied>());
      });
      await save(parent, Grant.search);
      final extra = await root('another');
      expect(
        (await sharing.list(peer())).folders
            .singleWhere((f) => f.id == extra.id)
            .grant,
        Grant.none,
      );
      expect(
        (await SharingRepository(caller.db).read(caller.policy.peers.single))
            .count,
        0,
      );
    },
  );

  test('TLS identity fixes the peer, root filters only narrow and retrieval needs both', () async {
    await pair(caller);
    final other = await create('other');
    await pair(other);
    await save(parent, Grant.search);
    await inside((c) async {
      final allow = await scope(c) as Allowed;
      expect(allow.rootIds, {parent.id});
      expect(allow.deviceId, caller.id);
      expect(() => allow.rootIds.add(child.id), throwsUnsupportedError);
      for (final id in [child.id, 'f' * 32, '', '*', caller.id]) {
        expect(await scope(c, id: id), isA<Denied>());
      }
      expect(await retrieve(c, parent.id), isA<Denied>());
      await save(parent, Grant.searchAndRetrieve);
      expect(await retrieve(c), isA<Denied>());
      expect(await retrieve(c, child.id), isA<Denied>());
      expect(await retrieve(c, parent.id), isA<Allowed>());
      expect(await scope(c, id: parent.id), isA<Allowed>());
      await save(parent, Grant.search);
      expect(await retrieve(c, parent.id), isA<Denied>());
    });
    await inside((c) async {
      expect(await scope(c, id: parent.id), isA<Denied>());
    }, client: other);
  });

  test(
    'scope is applied in both SQL ranking bands before the page limit',
    () async {
      await pair(caller);
      await save(parent, Grant.search);
      for (final name in ['key', 'key-a', 'a-key']) {
        await insert(child, name);
      }
      for (final name in ['key-z', 'z-key']) {
        await insert(parent, name);
      }
      expect((await search.search('key', limit: 1)).results.single.name, 'key');
      await inside((c) async {
        final auth = await scope(c);
        final hits = await search.searchScoped(
          auth,
          'key',
          extension: '.TXT',
          limit: 2,
        );
        expect(hits.map((h) => h.name), ['key-z', 'z-key']);
        expect(
          await search.searchScoped(auth, 'key', rootId: child.id),
          isEmpty,
        );
        expect(
          await search.searchScoped(auth, 'key', rootId: "' OR 1=1 --"),
          isEmpty,
        );
        expect(
          await LocalSearchRepository(caller.db).searchScoped(auth, 'key'),
          isEmpty,
        );
        await expectLater(
          search.searchScoped(auth, 'key', limit: 201),
          throwsA(isA<DatabaseException>()),
        );
      });
    },
  );

  test(
    'overlap is additive even for the same object, never a nested deny',
    () async {
      await pair(caller);
      for (final r in [parent, child]) {
        await insert(r, 'same.txt', locator: 'top/child/same.txt');
      }
      await save(parent, Grant.search);
      await inside((c) async {
        Future<Set<String>> hits() async => (await search.searchScoped(
          await scope(c),
          'same',
        )).map((h) => h.rootId).toSet();
        expect(await hits(), {parent.id});
        await save(child, Grant.search);
        expect(await hits(), {parent.id, child.id});
        await save(parent, Grant.none);
        expect(await hits(), {child.id});
      });
    },
  );

  test(
    'one row, restart, timestamps, constraints and offline withdrawal',
    () async {
      await pair(caller);
      await save(parent, Grant.search);
      final created = (await owner.db.select(
        'SELECT created_at FROM peer_root_grants',
      )).single;
      await save(parent, Grant.searchAndRetrieve);
      await save(parent, Grant.searchAndRetrieve);
      for (final mutation in [
        'search_metadata=0',
        'retrieve_file=2',
        'modified_at=0',
      ]) {
        await expectLater(
          owner.db.execute('UPDATE peer_root_grants SET $mutation'),
          throwsA(isA<DatabaseException>()),
        );
      }
      final old = peer();
      await sharing.close();
      await engine.dispose();
      await owner.restart();
      configure();
      final row = (await owner.db.select('SELECT * FROM peer_root_grants'))
          .single;
      expect(row['created_at'], created['created_at']);
      expect(row['retrieve_file'], 1);
      expect(sharing.canConfigure(old), isFalse);
      enabled = false;
      owner.policy.deactivate();
      await save(parent, Grant.none);
      expect((await sharing.list(peer())).total, 0);
    },
  );

  test(
    'rejected update rolls back and no stale editor can re-enable access',
    () async {
      await pair(caller);
      await save(parent, Grant.search);
      final old = await store.revision(peer());
      await owner.db.execute(
        "CREATE TRIGGER reject AFTER UPDATE ON peer_root_grants BEGIN SELECT RAISE(ABORT,'no'); END",
      );
      await expectLater(
        save(parent, Grant.searchAndRetrieve),
        throwsA(SharingIssue.unconfirmed),
      );
      expect(await store.revision(peer()), old);
      expect(
        (await store.read(peer(), grantedOnly: true)).rows.single.grant,
        Grant.search,
      );
      await sharing.withdrawAll(peer(), revision: old);
      await expectLater(
        sharing.setGrant(peer(), parent.id, Grant.search, revision: old),
        throwsA(SharingIssue.unconfirmed),
      );
      expect((await sharing.list(peer())).total, 0);
    },
  );

  test(
    'lost write acknowledgements resolve by read-back without replay',
    () async {
      await pair(caller);
      final lost = _LostReply(owner.db);
      configure(repository: lost);
      await save(parent, Grant.search);
      await save(parent, Grant.none);
      expect(lost.writes, 2);
      expect((await sharing.list(peer())).total, 0);
    },
  );

  test('revocation racing a write deletes grants and stale relationships stay rejected after fresh pairing', () async {
    await pair(caller);
    final old = peer();
    final change = sharing.setGrant(old, parent.id, Grant.search, revision: 0);
    final blocked = expectLater(change, throwsA(SharingIssue.unconfirmed));
    await owner.policy.revoke(old.id);
    await blocked;
    expect(sharing.canConfigure(old), isFalse);
    expect(await owner.db.select('SELECT * FROM peer_root_grants'), isEmpty);
    await caller.policy.revoke(owner.id);
    await pair(caller);
    expect((await sharing.list(peer())).total, 0);
    await expectLater(
      sharing.setGrant(
        old,
        child.id,
        Grant.search,
        revision: await store.revision(peer()),
      ),
      throwsA(SharingIssue.untrusted),
    );
    await store.write(
      old,
      parent.id,
      Grant.search,
      await store.revision(peer()),
    );
    expect((await sharing.list(peer())).total, 0);
  });

  test(
    'withdrawal fences active scope and queued results, ping still works',
    () async {
      await pair(caller);
      await save(parent, Grant.search);
      await insert(parent, 'fixture');
      late Allowed prior;
      await inside((c) async {
        prior = await scope(c) as Allowed;
        expect(await search.searchScoped(prior, 'fixture'), hasLength(1));
        final pending = sharing.withdrawAll(peer(), revision: prior.revision);
        expect(prior.current, isFalse);
        await pending;
        expect(await scope(c), isA<Denied>());
        await save(parent, Grant.search);
        expect(await prior.revalidate(), isFalse);
        expect(await search.searchScoped(prior, 'fixture'), isEmpty);
        final fresh = await scope(c) as Allowed;
        expect(fresh.current, isTrue);
        prior = fresh;
      });
      expect(prior.current, isFalse);
      await caller.ping(owner);
    },
  );

  test(
    'a durable revision rejects a change even outside the service epoch',
    () async {
      await pair(caller);
      await save(parent, Grant.search);
      await inside((c) async {
        final approved = await scope(c) as Allowed;
        await store.write(peer(), parent.id, Grant.none, approved.revision);
        await store.write(
          peer(),
          parent.id,
          Grant.search,
          await store.revision(peer()),
        );
        expect(await approved.revalidate(), isFalse);
      });
    },
  );

  for (final mode in [
    'withdraw',
    'global',
    'remove',
    'shutdown',
    'worker',
    'network',
  ]) {
    test('$mode during a suspended root check denies disclosure', () async {
      await pair(caller);
      await save(parent, Grant.search);
      final entered = Completer<void>(), release = Completer<void>();
      probe = (_, _) async {
        entered.complete();
        await release.future;
        return true;
      };
      await inside((c) async {
        final checking = scope(c);
        await entered.future;
        expect((await scope(c) as Denied).reason, SharingIssue.busy);
        Future<void>? closing;
        switch (mode) {
          case 'withdraw':
            await save(parent, Grant.none);
          case 'remove':
            await engine.remove(parent.id);
          case 'global':
            await owner.policy.revoke(caller.id);
          case 'shutdown':
            closing = sharing.close();
          case 'worker':
            await expectLater(
              owner.db.execute('BEGIN IMMEDIATE'),
              throwsA(isA<DatabaseException>()),
            );
          case 'network':
            enabled = false;
        }
        release.complete();
        expect(await checking, isA<Denied>());
        await closing;
      }, disconnect: mode == 'global' || mode == 'worker');
      if (mode == 'remove') {
        final again = await root(parent.locator);
        expect(again.id, isNot(parent.id));
        probe = (_, _) async => true;
        expect((await sharing.list(peer())).total, 0);
      }
    });
  }

  test(
    'simulated lost SAF ownership blocks history, retaining the stored choice',
    () async {
      await pair(caller);
      configure(platform: IndexedPlatform.android);
      final tree = await root(
        'tree',
        platform: IndexedPlatform.android,
        claim: 'fixture',
      );
      final legacy = await root('legacy', platform: IndexedPlatform.android);
      await insert(tree, 'retained');
      await save(tree, Grant.searchAndRetrieve);
      await save(legacy, Grant.search);
      await inside((c) async {
        probe = (_, claim) async => claim == 'fixture';
        expect((await scope(c) as Allowed).rootIds, {tree.id});
        probe = (_, _) async => false;
        expect(await scope(c), isA<Denied>());
        expect(await retrieve(c, tree.id), isA<Denied>());
        expect((await search.search('retained')).results, hasLength(1));
        expect((await sharing.list(peer())).total, 2);
      });
    },
  );

  test(
    'a stalled OS probe fails closed without accumulating additional probes',
    () async {
      final release = Completer<bool>();
      var calls = 0;
      probe = (_, _) {
        calls++;
        return release.future;
      };
      expect(await engine.availableForSharing(parent), isFalse);
      expect(await engine.availableForSharing(child), isFalse);
      expect(calls, 1);
      release.complete(true);
      await Future<void>.delayed(Duration.zero);
      expect(await engine.availableForSharing(child), isTrue);
      expect(calls, 2);
    },
  );

  test('loss after the SQL page was built discards the whole page', () async {
    await pair(caller);
    await save(parent, Grant.search);
    await insert(parent, 'match');
    await inside((c) async {
      final access = await scope(c) as Allowed;
      var probes = 0;
      probe = (_, _) async => ++probes == 1;
      expect(await search.searchScoped(access, 'match'), isEmpty);
      expect(probes, 2);
      expect((await search.search('match')).results, hasLength(1));
    });
  });

  test(
    'a legacy owner rebind clears any stored choice for that registration',
    () async {
      await pair(caller);
      final legacy = await root('legacy', platform: IndexedPlatform.android);
      await save(legacy, Grant.search);
      final updated = await roots.create(
        displayName: 'Fixture',
        locator: 'legacy',
        platform: IndexedPlatform.android,
        createdAt: DateTime.now(),
        safOwner: 'new-owner',
      );
      expect(updated.id, legacy.id);
      expect((await sharing.list(peer())).total, 0);
    },
  );

  test('expired trust stays visible only for revocation', () async {
    final old = await caller.identity.openCertificate(
      issued: DateTime.now().subtract(const Duration(days: 740)),
    );
    addTearDown(old.dispose);
    await owner.registry.recordApproval(
      TrustedPeer(
        old.bundle,
        owner.id,
        requestId(),
        requestId(),
        DateTime.now().subtract(const Duration(days: 739)),
      ),
    );
    await owner.policy.load();
    expect(owner.policy.pinsFor(caller.endpoint.address), isEmpty);
    expect(sharing.canConfigure(peer()), isFalse);
    await expectLater(sharing.list(peer()), throwsA(SharingIssue.untrusted));
    await expectLater(
      save(parent, Grant.search),
      throwsA(SharingIssue.untrusted),
    );
  });

  test(
    'busy worker rejects changes without queueing an eventual grant',
    () async {
      await pair(caller);
      final pending = List.generate(64, (_) => owner.db.select('SELECT 1'));
      await expectLater(
        sharing.setGrant(peer(), parent.id, Grant.search, revision: 0),
        throwsA(SharingIssue.unconfirmed),
      );
      await Future.wait(pending);
      expect((await sharing.list(peer())).total, 0);
    },
  );

  test('registration without publication is unavailable, even with a stored choice', () async {
    await pair(caller);
    final pending = await roots.create(
      displayName: 'fixture',
      locator: 'pending',
      platform: IndexedPlatform.windows,
      createdAt: DateTime.now(),
    );
    await save(pending, Grant.search);
    await inside((c) async {
      expect(await scope(c), isA<Denied>());
    });
  });

  test(
    'cleanup failure rolls back the tombstone and keeps the pin blocked',
    () async {
      await pair(caller);
      await save(parent, Grant.search);
      await owner.db.execute(
        'CREATE TRIGGER ignored BEFORE DELETE ON peer_root_grants BEGIN SELECT RAISE(IGNORE); END',
      );
      await expectLater(owner.policy.revoke(caller.id), throwsA(anything));
      expect(sharing.canConfigure(peer()), isFalse);
      expect(
        await owner.db.select(
          'SELECT 1 FROM peer_trust WHERE revoked_at IS NULL',
        ),
        hasLength(1),
      );
      await owner.db.execute('DROP TRIGGER ignored');
      await owner.policy.revoke(caller.id);
      expect(await owner.db.select('SELECT 1 FROM peer_root_grants'), isEmpty);
    },
  );

  test('actual NTFS missing and private roots fail closed', () async {
    await pair(caller);
    final private = await Directory('${temp.path}/private').create();
    final candidate = await Directory('${temp.path}/approved').create();
    final live = await root(candidate.path),
        excluded = await root(private.path);
    final scanner = WindowsFileScanner.forSyntheticFixture(
      fixturePrivatePath: private.path,
    );
    probe = (path, _) => scanner.canOpenRoot(path);
    await save(live, Grant.search);
    await save(excluded, Grant.search);
    await inside((c) async {
      final result = await scope(c) as Allowed;
      expect(result.rootIds, {live.id});
      await candidate.delete();
      expect(await result.revalidate(), isFalse);
      expect(await scope(c), isA<Denied>());
    });
  }, skip: !Platform.isWindows);

  test(
    'editor is paged, caps live checks, and withdraws across pages',
    () async {
      await pair(caller);
      for (var i = 0; i < SharingService.maxGrants; i++) {
        await save(await root('extra-$i'), Grant.search);
      }
      await expectLater(
        save(parent, Grant.search),
        throwsA(SharingIssue.unconfirmed),
      );
      final first = await sharing.list(peer());
      expect(first.folders, hasLength(SharingRepository.pageSize));
      expect(first.hasNext, isTrue);
      expect(first.total, SharingService.maxGrants);
      final second = await sharing.list(peer(), page: 1);
      expect(
        first.folders.toSet().intersection(second.folders.toSet()),
        isEmpty,
      );
      await sharing.withdrawAll(peer(), revision: first.revision);
      expect((await sharing.list(peer())).total, 0);
    },
  );
}
