import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/database/database_migrations.dart';
import 'package:seekspan/core/database/database_schema.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/core/networking/protocol/diagnostic_http.dart';
import 'package:seekspan/core/security/identity/identity.dart';
import 'package:seekspan/features/devices/data/peer_registry.dart';
import 'package:seekspan/features/search/data/local_search_repository.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:seekspan/features/indexing/data/indexed_root_repository.dart';

import 'memory_store.dart';

void main() {
  late Directory dir;
  late String path;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('trust-v4-');
    path = '${dir.path}/fixture.db';
    addTearDown(() => dir.delete(recursive: true));
  });
  Database legacy() {
    final db = sqlite3.open(path);
    db.execute(createIndexedRoots);
    db.execute(createFiles);
    db.execute(createFilesRootIdIndex);
    db.execute(createIndexingSchema);
    db.execute(createFilenameSearch);
    db.execute('''
INSERT INTO indexed_roots(id,display_name,locator,platform,status,created_at) VALUES('r','fixture','x','android','indexed',1);
INSERT INTO files(id,root_id,name,extension,locator,indexed_at) VALUES('f','r','Preserved.txt','txt','x',1);
INSERT INTO index_runs(id,root_id,status,inserted) VALUES('old','r','success',1);
PRAGMA user_version=3;
''');
    return db;
  }

  Future<DatabaseService> open() async {
    final db = await DatabaseService.open(databasePath: path);
    addTearDown(db.close);
    return db;
  }

  test(
    'v3 upgrade preserves publication IDs, search index and run history',
    () async {
      legacy().close();
      final db = await open();
      expect(db.capabilities.schemaVersion, 7);
      final hit = (await LocalSearchRepository(db).search('preserved'))
          .results
          .single;
      expect(hit.fileId, 'f');
      expect(hit.rootId, 'r');
      expect(await db.select('SELECT id,status,inserted FROM index_runs'), [
        {'id': 'old', 'status': 'success', 'inserted': 1},
      ]);
      expect(await db.select('PRAGMA integrity_check'), [
        {'integrity_check': 'ok'},
      ]);
      expect(await PeerRegistry(db).load(), isEmpty);
    },
  );
  test('v4 upgrade preserves trust, tombstones, files and history without any grants', () async {
    final local = await DeviceIdentityService(MemoryStore()).openCertificate();
    final remote = await DeviceIdentityService(MemoryStore()).openCertificate();
    final revoked = await DeviceIdentityService(MemoryStore())
        .openCertificate();
    for (final cert in [local, remote, revoked]) {
      addTearDown(cert.dispose);
    }
    final fixture = legacy();
    fixture.execute(createPeerTrust);
    fixture.userVersion = 4;
    fixture.execute('INSERT INTO local_certificate VALUES(1,?)', [
      local.bundle.encode(),
    ]);
    for (final cert in [remote, revoked]) {
      fixture.execute('INSERT INTO peer_trust VALUES(?,?,?,?,?,?,?)', [
        cert.bundle.id,
        cert.bundle.encode(),
        local.bundle.id,
        requestId(),
        requestId(),
        15,
        cert == revoked ? 17 : null,
      ]);
    }
    final before = fixture
        .select('SELECT * FROM peer_trust ORDER BY device_id')
        .map((row) => Map<String, Object?>.of(row))
        .toList();
    fixture.close();
    final db = await open();
    expect(db.capabilities.schemaVersion, 7);
    expect(
      await db.select('SELECT * FROM peer_trust ORDER BY device_id'),
      before,
    );
    expect((await PeerRegistry(db).load()).single.id, remote.bundle.id);
    expect(await db.select('SELECT bundle FROM local_certificate'), [
      {'bundle': local.bundle.encode()},
    ]);
    expect(await db.select('SELECT * FROM peer_root_grants'), isEmpty);
    expect(await db.select('PRAGMA foreign_key_check'), isEmpty);
    expect(
      await db.select("SELECT id FROM index_runs WHERE status='success'"),
      [
        {'id': 'old'},
      ],
    );
    expect(
      await db.select(
        "SELECT id,root_id FROM files INDEXED BY files_by_search_name WHERE folded='preserved.txt'",
      ),
      [
        {'id': 'f', 'root_id': 'r'},
      ],
    );
  });

  test(
    'v5 to v6 preserves IDs and grant revision without inventing evidence',
    () async {
      final old = legacy();
      old.execute(createPeerTrust);
      old.execute(createSharing);
      old.userVersion = 5;
      old.execute(
        "UPDATE indexed_roots SET platform='windows',last_indexed_at=2",
      );
      final peer = 'a' * 64;
      old.execute("INSERT INTO peer_trust VALUES(?,?,?,?,?,1,NULL)", [
        peer,
        'test',
        'b' * 64,
        requestId(),
        requestId(),
      ]);
      old.execute("INSERT INTO peer_root_grants VALUES(?,'r',1,1,1,1)", [peer]);
      final trust = Map<String, Object?>.of(
        old.select('SELECT * FROM peer_trust').single,
      );
      final metadata = Map<String, Object?>.of(
        old.select('SELECT * FROM files').single,
      );
      old.close();
      final db = await open();
      expect(await db.select('SELECT * FROM peer_trust'), [trust]);
      expect(await db.select('SELECT * FROM files'), [
        {...metadata, 'object_evidence': null},
      ]);
      final hit = (await LocalSearchRepository(db).search('preserved'))
          .results
          .single;
      expect(hit.fileId, 'f');
      expect(hit.canRetrieve, isFalse);
      final summary = (await IndexedRootRepository(
        db,
      ).summaries()).single.summary;
      expect(summary.needsIdentityRefresh, isTrue);
      expect(summary.files, 1);
      expect(
        (await db.select('SELECT revision FROM sharing_state'))
            .single['revision'],
        1,
      );
      expect(
        (await db.select(
          'SELECT retrieve_file FROM peer_root_grants WHERE device_id=?',
          [peer],
        )).single['retrieve_file'],
        1,
      );
      expect(await db.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );
  test('v6 rollback on staging conflict leaves v5 intact', () {
    final old = legacy();
    addTearDown(old.close);
    old.execute(createPeerTrust);
    old.execute(createSharing);
    old.userVersion = 5;
    old.execute('ALTER TABLE staged_files ADD COLUMN object_evidence TEXT');
    expect(() => migrateDatabase(old), throwsA(isA<SqliteException>()));
    expect(old.userVersion, 5);
    expect(
      old.select(
        "SELECT * FROM pragma_table_info('files') WHERE name='object_evidence'",
      ),
      isEmpty,
    );
    expect(old.select("SELECT id FROM files").single['id'], 'f');
  });

  test('v5 failure rolls back schema and preserves v4 data', () {
    final fixture = legacy();
    addTearDown(fixture.close);
    fixture.execute(createPeerTrust);
    fixture.userVersion = 4;
    fixture.execute('CREATE TABLE peer_root_grants(existing TEXT)');
    expect(() => migrateDatabase(fixture), throwsA(isA<SqliteException>()));
    expect(fixture.userVersion, 4);
    expect(
      fixture.select("SELECT 1 FROM sqlite_schema WHERE name='sharing_state'"),
      isEmpty,
    );
    expect(fixture.select('SELECT id FROM files').single['id'], 'f');
  });

  test('failed v4 DDL rolls back the entire migration', () {
    final db = legacy();
    addTearDown(db.close);
    db.execute('CREATE TABLE peer_trust(existing TEXT)');
    expect(() => migrateDatabase(db), throwsA(isA<SqliteException>()));
    expect(db.userVersion, 3);
    expect(
      db.select("SELECT 1 FROM sqlite_schema WHERE name='local_certificate'"),
      isEmpty,
    );
    expect(db.select('SELECT id FROM files').single['id'], 'f');
  });
  test(
    'public certificate witnesses missing storage and prevents a new key',
    () async {
      final registry = PeerRegistry(await open());
      final original = DeviceIdentityService(MemoryStore());
      (await registry.openLocal(original)).dispose();
      final missing = MemoryStore();
      final service = DeviceIdentityService(
        missing,
        mayCreate: registry.mayCreateIdentity,
      );
      await expectLater(service.initialize(), throwsA(IdentityFailure.invalid));
      expect(missing.writes, 0);
    },
  );
  test(
    'expired local leaf requires explicit renewal keeping the same key',
    () async {
      final db = await open();
      final registry = PeerRegistry(db);
      final identity = DeviceIdentityService(MemoryStore());
      final old = await identity.openCertificate(
        issued: DateTime.now().subtract(const Duration(days: 735)),
      );
      addTearDown(old.dispose);
      await db.execute('INSERT INTO local_certificate VALUES(1,?)', [
        old.bundle.encode(),
      ]);
      await expectLater(
        registry.openLocal(identity),
        throwsA(BundleFailure.expired),
      );
      final next = await registry.openLocal(identity, renew: true);
      addTearDown(next.dispose);
      expect(next.bundle.id, old.bundle.id);
      expect(next.bundle.certificateId, isNot(old.bundle.certificateId));
      await expectLater(
        registry.openLocal(identity, renew: true),
        throwsA(BundleFailure.invalid),
      );
    },
  );
  test(
    'damaged trust disables peer loading without affecting the local index',
    () async {
      legacy().close();
      final db = await open();
      await db.execute('INSERT INTO peer_trust VALUES(?,?,?,?,?,?,NULL)', [
        'a' * 64,
        '{}',
        'b' * 64,
        requestId(),
        requestId(),
        1,
      ]);
      await expectLater(
        PeerRegistry(db).load(),
        throwsA(BundleFailure.invalid),
      );
      expect(
        (await LocalSearchRepository(db).search('preserved'))
            .results
            .single
            .fileId,
        'f',
      );
      expect(await db.select('SELECT * FROM peer_trust'), hasLength(1));
    },
  );
}
