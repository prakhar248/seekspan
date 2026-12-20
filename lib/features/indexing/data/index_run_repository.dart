import '../../../core/database/database_service.dart';
import '../application/indexing_session.dart';
import '../domain/scanned_file.dart';

class IndexRunRepository {
  const IndexRunRepository(this.database);
  final DatabaseService database;
  Future<void> begin(String id, String root) => database.admitIndexRequest(
    () => database.execute(
      "INSERT INTO index_runs(id,root_id,status) VALUES(?,?,'running')",
      [id, root],
    ),
  );
  Future<void> stage(String id, List<ScannedFile> files) =>
      database.admitIndexRequest(
        () => database.executeBatch(
          '''INSERT INTO staged_files(run_id,locator,name,extension,relative_path,size_bytes,modified_at,mime_type,object_evidence)
       VALUES(?,?,?,?,?,?,?,?,?)''',
          files.map(
            (f) => [
              id,
              f.locator,
              f.name,
              f.extension,
              f.relativePath,
              f.sizeBytes,
              f.modifiedAtEpochMs,
              f.mimeType,
              f.objectEvidence,
            ],
          ),
        ),
      );
  Future<void> end(String id, IndexOutcome outcome) =>
      database.admitIndexRequest(
        () => database.execute(
          "UPDATE index_runs SET status=? WHERE id=? AND status='running'",
          [outcome.name, id],
        ),
      );
  Future<IndexResult> publish(String id, int count) async => _result(
    await database.admitIndexRequest(() => database.publishIndex(id, count)),
  );

  /// After a worker restart, startup recovery has already settled running rows.
  Future<IndexResult?> lookup(String id) async {
    final rows = await database.admitIndexRequest(
      () => database.select('SELECT * FROM index_runs WHERE id=?', [id]),
    );
    if (rows.isEmpty || rows.single['status'] == 'running') return null;
    return _result(rows.single);
  }

  IndexResult _result(DatabaseRow row) => IndexResult(
    row['root_id'] as String,
    row['id'] as String,
    IndexOutcome.values.byName(row['status'] as String),
    publicationDuration: switch (row['publication_us']) {
      final int us => Duration(microseconds: us),
      _ => null,
    },
    counts: row['status'] == 'success'
        ? (
            inserted: row['inserted'] as int,
            updated: row['updated'] as int,
            removed: row['removed'] as int,
            unchanged: row['unchanged'] as int,
          )
        : null,
  );
}
