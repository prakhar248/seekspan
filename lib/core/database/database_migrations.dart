import 'package:sqlite3/sqlite3.dart';

import 'database_exception.dart';
import 'database_schema.dart';
import 'ocr_schema.dart';

const currentSchemaVersion = 7;

int migrateDatabase(Database database) {
  final version = _readSupportedVersion(database);
  if (version == currentSchemaVersion) return version;

  return inWriteTransaction(database, () {
    // Another connection may have migrated while this one waited for its lock.
    final startingVersion = _readSupportedVersion(database);
    for (
      var target = startingVersion + 1;
      target <= currentSchemaVersion;
      target++
    ) {
      switch (target) {
        case 1:
          _createVersionOne(database);
        case 2:
          database.execute(createIndexingSchema);
        case 3:
          database.execute(createFilenameSearch);
        case 4:
          database.execute(createPeerTrust);
        case 5:
          database.execute(createSharing);
        case 6:
          // A v5 path cannot tell us which NTFS object the scanner inspected.
          database.execute('ALTER TABLE files ADD COLUMN object_evidence TEXT');
          database.execute(
            'ALTER TABLE staged_files ADD COLUMN object_evidence TEXT',
          );
        case 7:
          database.execute(createImageText);
      }
      database.execute('PRAGMA user_version = $target');
    }
    return currentSchemaVersion;
  });
}

int _readSupportedVersion(Database database) {
  final version =
      database.select('PRAGMA user_version').single.values.single as int;
  if (version > currentSchemaVersion) {
    throw const DatabaseException(
      DatabaseError.unsupportedSchema,
      'The index was created by a newer version of Seekspan.',
    );
  }
  if (version < 0) throw _unrecognizedSchema;
  return version;
}

const _unrecognizedSchema = DatabaseException(
  DatabaseError.unrecognizedSchema,
  'The file does not contain a recognized Seekspan index.',
);

void _createVersionOne(Database database) {
  // Fresh SQLite files are empty. Refuse to claim an unrelated database.
  if (database.select('SELECT 1 FROM main.sqlite_schema LIMIT 1').isNotEmpty) {
    throw _unrecognizedSchema;
  }
  database.execute(createIndexedRoots);
  database.execute(createFiles);
  database.execute(createFilesRootIdIndex);
}

T inWriteTransaction<T>(Database database, T Function() operation) {
  database.execute('BEGIN IMMEDIATE');
  try {
    final result = operation();
    database.execute('COMMIT');
    return result;
  } catch (_) {
    if (!database.autocommit) database.execute('ROLLBACK');
    rethrow;
  }
}
