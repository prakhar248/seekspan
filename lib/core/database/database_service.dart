import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import 'database_exception.dart';
import 'database_migrations.dart';

part 'database_worker.dart';
part 'index_publication.dart';

typedef DatabaseRow = Map<String, Object?>;

final class DatabaseCapabilities {
  const DatabaseCapabilities({
    required this.schemaVersion,
    required this.sqliteVersion,
    required this.journalMode,
    required this.fts5Available,
  });

  final int schemaVersion;
  final String sqliteVersion;
  final String journalMode;
  final bool fts5Available;
}

/// One instance owns one worker. Open it when the index is first needed and
/// share it across repositories. Its owner must await [close] when finished.
final class DatabaseService {
  DatabaseService._(this.databasePath) {
    _events.listen(_handleEvent);
  }

  static const _startupTimeout = Duration(seconds: 15);
  static const _maxPendingRequests = 64;
  static const maxBatchSize = 500;
  static const maxPageSize = 200;

  static void validatePageLimit(int limit) {
    if (limit < 1 || limit > maxPageSize) {
      throw const DatabaseException(
        DatabaseError.invalidInput,
        'The page size must be between 1 and $maxPageSize.',
      );
    }
  }

  final String databasePath;
  final _events = ReceivePort();
  final _ready = Completer<DatabaseCapabilities>();
  final _pending = <int, Completer<Object?>>{};
  Isolate? _worker;
  SendPort? _requests;
  Completer<void>? _closing;
  DatabaseException? _failure;
  var _stopped = false;
  var _nextId = 0;

  late final DatabaseCapabilities capabilities;
  bool get isOpen => !_stopped && _closing == null;

  /// Pass an absolute path with an existing parent for isolated tests.
  /// Production resolves seekspan.db under the OS application-support folder.
  static Future<DatabaseService> open({String? databasePath}) async {
    if (databasePath != null && !File(databasePath).isAbsolute) {
      throw const DatabaseException(
        DatabaseError.invalidInput,
        'An injected database location must be absolute.',
      );
    }
    final String path;
    try {
      path =
          databasePath ??
          (await getApplicationSupportDirectory().timeout(_startupTimeout)).uri
              .resolve('seekspan.db')
              .toFilePath();
    } catch (_) {
      throw const DatabaseException(
        DatabaseError.storageUnavailable,
        'The application storage location could not be opened.',
      );
    }

    final service = DatabaseService._(path);
    unawaited(service._spawn(path));
    try {
      service.capabilities = await service._ready.future.timeout(
        _startupTimeout,
      );
    } on TimeoutException {
      const failure = DatabaseException(
        DatabaseError.workerUnavailable,
        'The database worker did not start in time.',
      );
      service._stop(failure);
      throw failure;
    }
    return service;
  }

  Future<void> _spawn(String path) async {
    try {
      final worker = await Isolate.spawn(
        _runDatabaseWorker,
        (path, _events.sendPort),
        onExit: _events.sendPort,
        onError: _events.sendPort,
        debugName: 'seekspan-database',
      );
      if (_stopped) {
        worker.kill(priority: Isolate.immediate);
      } else {
        _worker = worker;
      }
    } catch (_) {
      _stop(_workerUnavailable);
    }
  }

  void _handleEvent(Object? event) {
    switch (event) {
      case (final SendPort requests, final DatabaseCapabilities info):
        _requests = requests;
        _ready.complete(info);
      case (final int id, final Object? result):
        final pending = _pending.remove(id);
        if (result is DatabaseException) {
          pending?.completeError(result);
        } else {
          pending?.complete(result);
        }
      case DatabaseException():
        _stop(event);
      case _WorkerControl.closed:
        _stop();
      default:
        // Exit notifications and uncaught errors use the same port. Never
        // forward the runtime's raw error or stack trace.
        _stop(_workerUnavailable);
    }
  }

  void _stop([DatabaseException? failure]) {
    if (_stopped) return;
    _stopped = true;
    _failure = failure;
    _requests = null;
    _events.close();
    if (failure != null) _worker?.kill(priority: Isolate.immediate);
    _worker = null;

    final error = failure ?? _workerUnavailable;
    if (!_ready.isCompleted) _ready.completeError(error);
    for (final pending in _pending.values) {
      pending.completeError(error);
    }
    _pending.clear();
    if (failure == null) {
      _closing?.complete();
    } else {
      _closing?.completeError(failure);
    }
  }

  Future<Object?> _send(
    _DatabaseOperation operation,
    String sql,
    List<Object?> arguments,
  ) async {
    if (_closing != null || _stopped) throw _failure ?? _databaseClosed;
    if (_pending.length >= _maxPendingRequests) {
      throw const DatabaseException(
        DatabaseError.busy,
        'Too many database requests are waiting.',
      );
    }

    final id = _nextId++;
    final pending = Completer<Object?>();
    _pending[id] = pending;
    try {
      _requests!.send((id, operation, sql, arguments));
    } on ArgumentError {
      _pending.remove(id);
      throw const DatabaseException(
        DatabaseError.invalidInput,
        'A database parameter has an unsupported type.',
      );
    }
    return pending.future;
  }

  bool _indexWaiting = false;

  /// One indexing operation may wait for admission while the 64 worker slots
  /// are full. Retry only a local admission rejection, never an executed write.
  Future<T> admitIndexRequest<T>(Future<T> Function() request) async {
    while (true) {
      try {
        return await request();
      } on DatabaseException catch (error) {
        if (error.kind != DatabaseError.busy ||
            error.sqliteCode != null ||
            _indexWaiting) {
          rethrow;
        }
        if (_pending.length < _maxPendingRequests) continue;
        _indexWaiting = true;
        try {
          await _pending.values.first.future.then<void>(
            (_) {},
            onError: (Object _) {},
          );
        } finally {
          _indexWaiting = false;
        }
      }
    }
  }

  /// SQL comes from trusted repository code. Bind metadata as arguments.
  Future<List<DatabaseRow>> select(
    String sql, [
    List<Object?> arguments = const [],
  ]) async =>
      await _send(_DatabaseOperation.select, sql, arguments)
          as List<DatabaseRow>;

  Future<int> execute(String sql, [List<Object?> arguments = const []]) async =>
      await _send(_DatabaseOperation.execute, sql, arguments) as int;

  /// Repeats one prepared statement in a single transaction.
  Future<void> executeBatch(String sql, Iterable<List<Object?>> rows) async {
    final batch = rows.take(maxBatchSize + 1).toList(growable: false);
    if (batch.length > maxBatchSize) {
      throw const DatabaseException(
        DatabaseError.invalidInput,
        'A database batch may contain at most $maxBatchSize rows.',
      );
    }
    if (batch.isEmpty) {
      if (_closing != null || _stopped) throw _failure ?? _databaseClosed;
      return;
    }
    await _send(_DatabaseOperation.batch, sql, batch);
  }

  Future<DatabaseRow> publishIndex(String run, int expectedFiles) async =>
      await _send(_DatabaseOperation.publish, '', [run, expectedFiles])
          as DatabaseRow;

  /// Finishes already accepted requests before closing the native connection.
  Future<void> close() {
    final closing = _closing;
    if (closing != null) return closing.future;
    if (_stopped) return Future<void>.value();

    final completion = _closing = Completer<void>();
    _requests!.send(_WorkerControl.close);
    return completion.future;
  }
}

const _workerUnavailable = DatabaseException(
  DatabaseError.workerUnavailable,
  'The database worker is unavailable.',
);
const _databaseClosed = DatabaseException(
  DatabaseError.closed,
  'The database is closed.',
);
