part of 'database_service.dart';

enum _DatabaseOperation { select, execute, batch, publish }

enum _WorkerControl { close, closed }

Future<void> _runDatabaseWorker((String, SendPort) startup) async {
  final (path, replies) = startup;
  final requests = ReceivePort();
  Database? opened;
  try {
    opened = sqlite3.open(path);
    final info = _configureDatabase(opened);
    replies.send((requests.sendPort, info));
  } catch (error) {
    requests.close();
    opened?.close();
    final failure = error is DatabaseException
        ? error
        : DatabaseException(
            DatabaseError.storageUnavailable,
            'The local index could not be initialized.',
            sqliteCode: error is SqliteException
                ? error.extendedResultCode
                : null,
          );
    Isolate.exit(replies, failure);
  }

  final database = opened;
  try {
    await for (final request in requests) {
      if (request == _WorkerControl.close) break;
      final (id, operation, sql, arguments) =
          request as (int, _DatabaseOperation, String, List<Object?>);
      Object? result;
      try {
        result = switch (operation) {
          _DatabaseOperation.publish => _publishIndex(
            database,
            arguments[0] as String,
            arguments[1] as int,
          ),
          _DatabaseOperation.select => [
            for (final row in database.select(sql, arguments))
              Map<String, Object?>.of(row),
          ],
          _DatabaseOperation.execute => _execute(database, sql, arguments),
          _DatabaseOperation.batch => _executeBatch(
            database,
            sql,
            arguments.cast<List<Object?>>(),
          ),
        };
        // Transactions must start and finish within a single worker request.
        if (!database.autocommit) throw StateError('Open database transaction');
      } catch (error) {
        if (!database.autocommit) {
          // An incomplete rollback makes the connection unsafe to reuse. The
          // service's error/exit handler fails all outstanding requests.
          rethrow;
        }
        result = _requestFailure(error);
      }
      replies.send((id, result));
    }
  } finally {
    requests.close();
    database.close();
  }
  Isolate.exit(replies, _WorkerControl.closed);
}

DatabaseCapabilities _configureDatabase(Database database) {
  database.execute('PRAGMA busy_timeout = 3000');
  database.execute('PRAGMA foreign_keys = ON');
  database.execute('PRAGMA synchronous = FULL');
  if (database.select('PRAGMA foreign_keys').single.values.single != 1) {
    throw const DatabaseException(
      DatabaseError.storageUnavailable,
      'The SQLite engine could not enforce foreign keys.',
    );
  }

  // Only the lifetime owner of the SQLite lock may recover abandoned runs.
  final lockMode = database
      .select('PRAGMA locking_mode = EXCLUSIVE')
      .single
      .values
      .single;
  if (lockMode != 'exclusive') {
    throw const DatabaseException(
      DatabaseError.storageUnavailable,
      'The exclusive index owner could not be established.',
    );
  }
  final schemaVersion = migrateDatabase(database);
  final journalMode =
      database.select('PRAGMA journal_mode = WAL').single.values.single
          as String;
  if (!const {'wal', 'delete', 'truncate', 'persist'}.contains(journalMode)) {
    throw const DatabaseException(
      DatabaseError.storageUnavailable,
      'The SQLite engine could not enable durable journaling.',
    );
  }
  inWriteTransaction(database, () {
    // Recovery is only safe after exclusive ownership. Quarantine repeated
    // interruptions (including a process death in a native decoder).
    database.execute("""
      UPDATE ocr_items SET state=CASE WHEN attempts>=3 THEN 'interrupted'
        ELSE 'pending' END WHERE state='running'
    """);
    database.execute(
      "UPDATE index_runs SET status='interrupted' WHERE status='running'",
    );
  });
  return DatabaseCapabilities(
    schemaVersion: schemaVersion,
    sqliteVersion:
        database.select('SELECT sqlite_version()').single.values.single
            as String,
    journalMode: journalMode,
    fts5Available: _probeFts5(database),
  );
}

bool _probeFts5(Database database) {
  try {
    database.execute(
      'CREATE VIRTUAL TABLE temp.seekspan_fts5_probe USING fts5(term)',
    );
  } on SqliteException catch (error) {
    if (error.resultCode == 1 && error.message == 'no such module: fts5') {
      return false;
    }
    rethrow;
  }

  try {
    database.execute('INSERT INTO temp.seekspan_fts5_probe VALUES (?)', [
      'probe',
    ]);
    final hits = database.select(
      'SELECT count(*) FROM temp.seekspan_fts5_probe WHERE term MATCH ?',
      ['probe'],
    );
    return hits.single.values.single == 1;
  } finally {
    database.execute('DROP TABLE temp.seekspan_fts5_probe');
  }
}

int _execute(Database database, String sql, List<Object?> arguments) {
  final statement = database.prepare(sql, checkNoTail: true);
  try {
    statement.execute(arguments);
    return database.updatedRows;
  } finally {
    statement.close();
  }
}

int _executeBatch(Database database, String sql, List<List<Object?>> rows) {
  inWriteTransaction(database, () {
    final statement = database.prepare(sql, checkNoTail: true);
    try {
      for (final row in rows) {
        statement.execute(row);
      }
    } finally {
      statement.close();
    }
  });
  return rows.length;
}

DatabaseException _requestFailure(Object error) {
  if (error is ArgumentError) {
    return const DatabaseException(
      DatabaseError.invalidInput,
      'A database parameter is invalid.',
    );
  }
  if (error is SqliteException) {
    return switch (error.resultCode) {
      5 || 6 => DatabaseException(
        DatabaseError.busy,
        'The local index is busy.',
        sqliteCode: error.extendedResultCode,
      ),
      19 => DatabaseException(
        DatabaseError.constraintViolation,
        'The metadata conflicts with an index constraint.',
        sqliteCode: error.extendedResultCode,
      ),
      _ => DatabaseException(
        DatabaseError.sqliteFailure,
        'The database operation failed.',
        sqliteCode: error.extendedResultCode,
      ),
    };
  }
  return const DatabaseException(
    DatabaseError.sqliteFailure,
    'The database operation failed.',
  );
}
