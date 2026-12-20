const createIndexedRoots = '''
CREATE TABLE indexed_roots (
  id TEXT PRIMARY KEY NOT NULL DEFAULT (lower(hex(randomblob(16)))),
  display_name TEXT NOT NULL CHECK (length(trim(display_name)) > 0),
  locator TEXT NOT NULL CHECK (length(locator) > 0),
  platform TEXT NOT NULL CHECK (platform IN ('windows', 'android')),
  created_at INTEGER NOT NULL,
  last_indexed_at INTEGER,
  status TEXT NOT NULL CHECK (status IN ('pending', 'indexed', 'inaccessible')),
  UNIQUE (platform, locator)
) STRICT
''';

const createFiles = '''
CREATE TABLE files (
  id TEXT PRIMARY KEY NOT NULL DEFAULT (lower(hex(randomblob(16)))),
  root_id TEXT NOT NULL REFERENCES indexed_roots(id) ON DELETE CASCADE,
  name TEXT NOT NULL CHECK (length(trim(name)) > 0),
  extension TEXT NOT NULL CHECK (instr(extension, '.') = 0),
  locator TEXT NOT NULL CHECK (length(locator) > 0),
  relative_path TEXT,
  size_bytes INTEGER CHECK (size_bytes >= 0),
  modified_at INTEGER,
  indexed_at INTEGER NOT NULL,
  mime_type TEXT,
  UNIQUE (root_id, locator)
) STRICT
''';

const createFilesRootIdIndex = '''
CREATE INDEX files_by_root_and_id ON files (root_id, id)
''';

const createIndexingSchema = '''
ALTER TABLE indexed_roots ADD COLUMN saf_owner TEXT;
CREATE TABLE index_runs (
  id TEXT PRIMARY KEY NOT NULL,
  root_id TEXT NOT NULL REFERENCES indexed_roots(id) ON DELETE CASCADE,
  status TEXT NOT NULL CHECK(status IN ('running','success','cancelled','incomplete',
    'rootFailed','unauthorized','invalidScan','scannerFailure','databaseFailure','interrupted')),
  inserted INTEGER, updated INTEGER, removed INTEGER, unchanged INTEGER
) STRICT;
CREATE UNIQUE INDEX single_active_run ON index_runs(status) WHERE status='running';
CREATE INDEX runs_by_root ON index_runs(root_id);
CREATE TABLE staged_files (
  run_id TEXT NOT NULL REFERENCES index_runs(id) ON DELETE CASCADE,
  locator TEXT NOT NULL CHECK(length(locator)>0),
  name TEXT NOT NULL CHECK(length(trim(name))>0),
  extension TEXT NOT NULL CHECK(instr(extension,'.')=0),
  relative_path TEXT, size_bytes INTEGER CHECK(size_bytes>=0),
  modified_at INTEGER, mime_type TEXT,
  PRIMARY KEY(run_id, locator)
) STRICT, WITHOUT ROWID;
CREATE TRIGGER finish_staging AFTER UPDATE OF status ON index_runs
WHEN OLD.status='running' AND NEW.status!='running'
BEGIN
  DELETE FROM staged_files WHERE run_id=NEW.id;
END;
CREATE TRIGGER protect_active_root BEFORE DELETE ON indexed_roots
WHEN EXISTS(SELECT 1 FROM index_runs WHERE root_id=OLD.id AND status='running')
BEGIN
  SELECT RAISE(ABORT,'active refresh');
END;
''';

// SQLite maintains this covering B-tree for every published file mutation.
const createFilenameSearch = '''
ALTER TABLE files ADD COLUMN folded TEXT GENERATED ALWAYS AS (lower(name)) VIRTUAL;
CREATE INDEX files_by_search_name ON files(folded, id, root_id, extension);
''';

// Public data only. A revoked row is a tombstone, never a candidate pin.
const createPeerTrust = '''
CREATE TABLE local_certificate (
  singleton INTEGER PRIMARY KEY CHECK(singleton=1),
  bundle TEXT NOT NULL CHECK(length(bundle) BETWEEN 1 AND 1300)
) STRICT;
CREATE TABLE peer_trust (
  device_id TEXT PRIMARY KEY CHECK(length(device_id)=64 AND device_id NOT GLOB '*[^0-9a-f]*'),
  bundle TEXT NOT NULL UNIQUE CHECK(length(bundle) BETWEEN 1 AND 1300),
  local_id TEXT NOT NULL CHECK(length(local_id)=64 AND local_id<>device_id),
  local_attempt TEXT NOT NULL UNIQUE CHECK(length(local_attempt)=36),
  remote_attempt TEXT NOT NULL CHECK(length(remote_attempt)=36 AND local_attempt<>remote_attempt),
  paired_at INTEGER NOT NULL,
  revoked_at INTEGER
) STRICT;
''';

// Absence is denial. The revision covers even a withdrawal and identical
// re-grant within the same clock tick.
const createSharing = '''
CREATE TABLE sharing_state (
  singleton INTEGER PRIMARY KEY CHECK(singleton=1),
  revision INTEGER NOT NULL CHECK(revision>=0)
) STRICT;
INSERT INTO sharing_state VALUES(1,0);

CREATE TABLE peer_root_grants (
  device_id TEXT NOT NULL REFERENCES peer_trust(device_id) ON DELETE CASCADE,
  root_id TEXT NOT NULL REFERENCES indexed_roots(id) ON DELETE CASCADE,
  search_metadata INTEGER NOT NULL CHECK(search_metadata=1),
  retrieve_file INTEGER NOT NULL CHECK(retrieve_file IN (0,1)),
  created_at INTEGER NOT NULL,
  modified_at INTEGER NOT NULL CHECK(modified_at>=created_at),
  PRIMARY KEY(device_id,root_id)
) STRICT, WITHOUT ROWID;
CREATE INDEX grants_by_root ON peer_root_grants(root_id);

CREATE TRIGGER clear_relationship_grants
AFTER UPDATE OF revoked_at,bundle,local_id,local_attempt,remote_attempt ON peer_trust
BEGIN
  DELETE FROM peer_root_grants WHERE device_id=OLD.device_id;
  SELECT RAISE(ABORT,'grant cleanup failed')
    WHERE EXISTS(SELECT 1 FROM peer_root_grants WHERE device_id=OLD.device_id);
END;

CREATE TRIGGER clear_rebound_grants
AFTER UPDATE OF saf_owner,locator,platform ON indexed_roots
WHEN NEW.saf_owner IS NOT OLD.saf_owner OR NEW.locator<>OLD.locator OR NEW.platform<>OLD.platform
BEGIN
  DELETE FROM peer_root_grants WHERE root_id=OLD.id;
END;

CREATE TRIGGER sharing_publication AFTER UPDATE OF status,last_indexed_at ON indexed_roots
WHEN EXISTS(SELECT 1 FROM peer_root_grants WHERE root_id=NEW.id)
BEGIN
  UPDATE sharing_state SET revision=revision+1;
END;
CREATE TRIGGER sharing_insert AFTER INSERT ON peer_root_grants
BEGIN
  UPDATE sharing_state SET revision=revision+1;
END;
CREATE TRIGGER sharing_update AFTER UPDATE ON peer_root_grants
BEGIN
  UPDATE sharing_state SET revision=revision+1;
END;
CREATE TRIGGER sharing_delete AFTER DELETE ON peer_root_grants
BEGIN
  UPDATE sharing_state SET revision=revision+1;
END;
''';
