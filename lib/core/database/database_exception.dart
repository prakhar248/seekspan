enum DatabaseError {
  invalidInput,
  constraintViolation,
  storageUnavailable,
  unsupportedSchema,
  unrecognizedSchema,
  sqliteFailure,
  busy,
  workerUnavailable,
  closed,
}

/// Safe to report to the UI. SQLite messages and isolate stack traces can
/// contain SQL values or local paths, so they never leave the worker.
final class DatabaseException implements Exception {
  const DatabaseException(this.kind, this.message, {this.sqliteCode});

  final DatabaseError kind;
  final String message;
  final int? sqliteCode;

  @override
  String toString() => 'DatabaseException (${kind.name}): $message';
}
