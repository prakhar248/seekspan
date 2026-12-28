// Each job has a private, never-reused integer key. Publication replaces the
// job on a substantive file change, fencing delayed native results even when
// two observations share the same timestamp and stable file ID.
const _images = "('jpg','jpeg','png','bmp','webp','tif','tiff')";

const createImageText =
    '''
ALTER TABLE peer_root_grants ADD COLUMN image_text INTEGER NOT NULL DEFAULT 0
  CHECK(image_text IN (0,1));
CREATE TABLE ocr_settings(
  singleton INTEGER PRIMARY KEY CHECK(singleton=1),
  enabled INTEGER NOT NULL CHECK(enabled IN (0,1)),
  revision INTEGER NOT NULL CHECK(revision>=0)
) STRICT;
INSERT INTO ocr_settings VALUES(1,0,0);
CREATE TABLE ocr_folders(
  root_id TEXT PRIMARY KEY REFERENCES indexed_roots(id) ON DELETE CASCADE
) STRICT;
CREATE TABLE ocr_items(
  ticket INTEGER PRIMARY KEY AUTOINCREMENT,
  file_id TEXT NOT NULL UNIQUE REFERENCES files(id) ON DELETE CASCADE,
  root TEXT NOT NULL REFERENCES ocr_folders(root_id) ON DELETE CASCADE,
  state TEXT NOT NULL DEFAULT 'pending' CHECK(state IN
    ('pending','running','ready','empty','invalid','unsupported','oversized',
     'unavailable','interrupted','recognition')),
  attempts INTEGER NOT NULL DEFAULT 0,
  retry_at INTEGER NOT NULL DEFAULT 0,
  processed_at INTEGER,
  engine TEXT, model TEXT, language TEXT,
  confidence INTEGER CHECK(confidence BETWEEN 0 AND 100),
  body TEXT CHECK(length(CAST(body AS BLOB)) BETWEEN 1 AND 16384),
  CHECK((state='ready')=(body IS NOT NULL))
) STRICT;
CREATE INDEX ocr_by_root ON ocr_items(root);
CREATE INDEX ocr_queue ON ocr_items(state,retry_at,ticket);
CREATE VIRTUAL TABLE ocr_fts USING fts5(body, content='ocr_items',
  content_rowid='ticket', tokenize='trigram');

CREATE TRIGGER ocr_enroll AFTER INSERT ON ocr_folders BEGIN
  INSERT INTO ocr_items(file_id,root)
    SELECT id,root_id FROM files WHERE root_id=NEW.root_id AND extension IN $_images;
END;
CREATE TRIGGER ocr_new AFTER INSERT ON files
WHEN NEW.extension IN $_images BEGIN
  INSERT INTO ocr_items(file_id,root)
    SELECT NEW.id,root_id FROM ocr_folders WHERE root_id=NEW.root_id;
END;
CREATE TRIGGER ocr_change AFTER UPDATE ON files
WHEN (OLD.name,OLD.extension,OLD.root_id,OLD.locator,OLD.relative_path,OLD.size_bytes,
      OLD.modified_at,OLD.mime_type,OLD.object_evidence) IS NOT
     (NEW.name,NEW.extension,NEW.root_id,NEW.locator,NEW.relative_path,NEW.size_bytes,
      NEW.modified_at,NEW.mime_type,NEW.object_evidence)
BEGIN
  DELETE FROM ocr_items WHERE file_id=OLD.id;
  INSERT INTO ocr_items(file_id,root)
    SELECT NEW.id,root_id FROM ocr_folders WHERE root_id=NEW.root_id
      AND NEW.extension IN $_images;
END;
CREATE TRIGGER ocr_access AFTER UPDATE OF saf_owner,locator,platform,status ON indexed_roots
WHEN NEW.status='inaccessible' OR NEW.saf_owner IS NOT OLD.saf_owner OR
     NEW.locator<>OLD.locator OR NEW.platform<>OLD.platform
BEGIN
  DELETE FROM ocr_folders WHERE root_id=OLD.id;
END;
CREATE TRIGGER ocr_withdraw AFTER DELETE ON ocr_folders BEGIN
  UPDATE peer_root_grants SET image_text=0 WHERE root_id=OLD.root_id AND image_text=1;
END;

CREATE TRIGGER ocr_publish AFTER UPDATE OF body ON ocr_items WHEN NEW.body IS NOT NULL
BEGIN
  INSERT INTO ocr_fts(rowid,body) VALUES(NEW.ticket,NEW.body);
  UPDATE ocr_settings SET revision=revision+1 WHERE EXISTS(
    SELECT 1 FROM peer_root_grants WHERE root_id=NEW.root AND image_text=1);
END;
CREATE TRIGGER ocr_unpublish BEFORE UPDATE OF body ON ocr_items WHEN OLD.body IS NOT NULL
BEGIN
  INSERT INTO ocr_fts(ocr_fts,rowid,body) VALUES('delete',OLD.ticket,OLD.body);
  UPDATE ocr_settings SET revision=revision+1 WHERE EXISTS(
    SELECT 1 FROM peer_root_grants WHERE root_id=OLD.root AND image_text=1);
END;
CREATE TRIGGER ocr_remove BEFORE DELETE ON ocr_items WHEN OLD.body IS NOT NULL
BEGIN
  INSERT INTO ocr_fts(ocr_fts,rowid,body) VALUES('delete',OLD.ticket,OLD.body);
  UPDATE ocr_settings SET revision=revision+1 WHERE EXISTS(
    SELECT 1 FROM peer_root_grants WHERE root_id=OLD.root AND image_text=1);
END;
''';
