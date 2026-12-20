part of 'database_service.dart';

DatabaseRow _publishIndex(Database db, String run, int expectedFiles) {
  final timer = Stopwatch()..start();
  final result = inWriteTransaction(db, () {
    final root = db.select(
      "SELECT root_id FROM index_runs WHERE id=? AND status='running'",
      [run],
    ).single['root_id'];
    final now = DateTime.now().millisecondsSinceEpoch;
    // Row-value IS compares nullable metadata without sentinel values.
    const equal =
        '(f.name,f.extension,f.relative_path,f.size_bytes,f.modified_at,f.mime_type,f.object_evidence) IS '
        '(s.name,s.extension,s.relative_path,s.size_bytes,s.modified_at,s.mime_type,s.object_evidence)';
    final counts = db
        .select(
          '''
        SELECT count(*) AS total, count(f.id) AS existing,
          count(*) FILTER (WHERE f.id IS NOT NULL AND $equal) AS unchanged
        FROM staged_files s LEFT JOIN files f ON f.root_id=? AND f.locator=s.locator
        WHERE s.run_id=?
      ''',
          [root, run],
        )
        .single;
    if (counts['total'] != expectedFiles) {
      throw StateError('Incomplete staging');
    }
    final existing = counts['existing'] as int;
    final unchanged = counts['unchanged'] as int;
    db.execute(
      '''
        INSERT INTO files(root_id,locator,name,extension,relative_path,size_bytes,modified_at,mime_type,object_evidence,indexed_at)
        SELECT ?,s.locator,s.name,s.extension,s.relative_path,s.size_bytes,s.modified_at,s.mime_type,s.object_evidence,?
        FROM staged_files s LEFT JOIN files f ON f.root_id=? AND f.locator=s.locator
        WHERE s.run_id=? AND (f.id IS NULL OR NOT $equal)
        ON CONFLICT(root_id,locator) DO UPDATE SET
          name=excluded.name, extension=excluded.extension, relative_path=excluded.relative_path,
          size_bytes=excluded.size_bytes, modified_at=excluded.modified_at,
          mime_type=excluded.mime_type, object_evidence=excluded.object_evidence, indexed_at=excluded.indexed_at
      ''',
      [root, now, root, run],
    );
    db.execute(
      '''
        DELETE FROM files WHERE root_id=? AND NOT EXISTS(
          SELECT 1 FROM staged_files s WHERE s.run_id=? AND s.locator=files.locator)
      ''',
      [root, run],
    );
    final removed = db.updatedRows;
    db.execute(
      "UPDATE indexed_roots SET status='indexed', last_indexed_at=? WHERE id=?",
      [now, root],
    );
    return Map<String, Object?>.of(
      db
          .select(
            '''
        UPDATE index_runs SET status='success',inserted=?,updated=?,removed=?,unchanged=?
        WHERE id=? RETURNING *
      ''',
            [
              expectedFiles - existing,
              existing - unchanged,
              removed,
              unchanged,
              run,
            ],
          )
          .single,
    );
  });
  timer.stop();
  result['publication_us'] = timer.elapsedMicroseconds;
  return result;
}
