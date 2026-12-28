import '../../../core/database/database_service.dart';
import '../../../core/filename.dart';
import '../../indexing/data/indexed_root_repository.dart';
import '../../indexing/domain/indexed_root.dart';
import '../domain/recognizer.dart';

typedef OcrJob = ({
  int ticket,
  int attempt,
  IndexedRoot root,
  DatabaseRow file,
});
typedef OcrStatus = ({
  bool enabled,
  Set<String> roots,
  Map<String, int> counts,
});

class OcrRepository {
  OcrRepository(this.db);
  final DatabaseService db;

  Future<OcrStatus> status() async {
    final rows = await db.select('''
      SELECT 'enabled' AS kind,NULL AS root,enabled AS n FROM ocr_settings
      UNION ALL SELECT 'folder',root_id,0 FROM ocr_folders
      UNION ALL SELECT state,NULL,count(*) FROM ocr_items GROUP BY state
    ''');
    return (
      enabled: rows.first['n'] == 1,
      roots: {
        for (final r in rows)
          if (r['kind'] == 'folder') r['root'] as String,
      },
      counts: {
        for (final r in rows.skip(1))
          if (r['root'] == null) r['kind'] as String: r['n'] as int,
      },
    );
  }

  Future<void> enable(bool value) async {
    await db.execute('UPDATE ocr_settings SET enabled=?', [value ? 1 : 0]);
  }

  Future<void> enroll(String id) async {
    await db.execute(
      'INSERT INTO ocr_folders(root_id) VALUES(?) ON CONFLICT DO NOTHING',
      [id],
    );
  }

  Future<void> remove([String? id]) async {
    await db.execute('DELETE FROM ocr_folders WHERE ?1 IS NULL OR root_id=?1', [
      id,
    ]);
  }

  Future<void> rebuild({required bool failuresOnly}) async {
    await db.execute("""
      UPDATE ocr_items SET state='pending',attempts=0,retry_at=0,body=NULL,
        confidence=NULL,processed_at=NULL,engine=NULL,model=NULL,language=NULL
      WHERE ${failuresOnly ? "state NOT IN ('pending','ready','empty','running')" : "1"}
    """);
  }

  Future<OcrJob?> claim() async {
    final rows = await db.select(
      """
      UPDATE ocr_items SET state='running',attempts=attempts+1 WHERE ticket=(
        SELECT ticket FROM ocr_items JOIN indexed_roots r ON r.id=root
        WHERE state='pending' AND retry_at<=? AND r.status='indexed'
          AND r.last_indexed_at IS NOT NULL AND (SELECT enabled FROM ocr_settings)=1
        ORDER BY retry_at,ticket LIMIT 1)
      RETURNING ticket, attempts
    """,
      [DateTime.now().millisecondsSinceEpoch],
    );
    if (rows.isEmpty) return null;
    final ticket = rows.single['ticket'] as int;
    final file = await db.select(
      '''
      SELECT r.locator AS tree,r.saf_owner,f.locator,f.relative_path,f.name,
        f.extension,f.size_bytes,f.modified_at,f.mime_type,f.object_evidence,o.root
      FROM ocr_items o JOIN files f ON f.id=o.file_id AND f.root_id=o.root
      JOIN indexed_roots r ON r.id=o.root WHERE o.ticket=?
    ''',
      [ticket],
    );
    if (file.isEmpty) return null;
    final root = await IndexedRootRepository(db)
        .getById(file.single['root'] as String);
    if (root == null) return null;
    return (
      ticket: ticket,
      attempt: rows.single['attempts'] as int,
      root: root,
      file: file.single,
    );
  }

  Future<int?> nextRetry() async =>
      (await db.select(
            "SELECT min(retry_at) AS due FROM ocr_items WHERE state='pending' AND retry_at>0"
            " AND root IN (SELECT id FROM indexed_roots WHERE status='indexed' AND last_indexed_at IS NOT NULL)",
          )).single['due']
          as int?;

  Future<void> release(int ticket) async {
    await db.execute(
      "UPDATE ocr_items SET state='pending',attempts=attempts-1 "
      "WHERE ticket=? AND state='running'",
      [ticket],
    );
  }

  Future<bool> finish(
    OcrJob job, {
    Recognition? result,
    OcrFailure? error,
  }) async {
    final text =
        result?.text
            .replaceAll(unsafeSnippet, ' ')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim() ??
        '';
    final retry = error == OcrFailure.unavailable && job.attempt < 3;
    final now = DateTime.now().millisecondsSinceEpoch;
    final state = retry
        ? 'pending'
        : error?.name ?? (text.isEmpty ? 'empty' : 'ready');
    final count = await db.execute(
      """
      UPDATE ocr_items SET state=?,retry_at=?,processed_at=?,engine=?,model=?,
        language=?,confidence=?,body=? WHERE ticket=? AND state='running'
        AND attempts=? AND (SELECT enabled FROM ocr_settings)=1
        AND root IN (SELECT id FROM indexed_roots WHERE status='indexed')
    """,
      [
        state,
        retry ? now + (job.attempt == 1 ? 5000 : 30000) : 0,
        now,
        engineVersion,
        modelVersion,
        language,
        result?.confidence,
        text.isEmpty ? null : text,
        job.ticket,
        job.attempt,
      ],
    );
    return count == 1;
  }
}
