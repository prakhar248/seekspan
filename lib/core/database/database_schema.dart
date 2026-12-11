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
