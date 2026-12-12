# ADR 0002 — Keep a local SQLite metadata index

**Status** — Accepted for the version 1 persistence layer. [ADR 0005](0005-transactional-index-publication.md) extends the design with schema v2, exclusive worker ownership and refresh publication. [ADR 0006](0006-local-filename-search.md) adds the v3 filename index.

## Context

An owner must be able to search after restart, including when peers are offline. A cancelled scan or an inaccessible subtree must never cause premature deletion of the previously published index.

## Decision

Use a private SQLite database per device for root records and file metadata. A dedicated Dart isolate owns the connection. The repositories use bound SQL, and each batch commits or rolls back as a unit. A future scan can stage its observations and publish a finished refresh in one transaction. See the [schema and storage model](../ARCHITECTURE.md#local-index-foundation).

## Dependencies and alternatives

| Option | Assessment |
| --- | --- |
| `sqlite3` | Selected. Version 3.9.3 is actively maintained, MIT-licensed, and supports Dart 3.10 and later, including Dart 3.14.2 in Flutter 3.50.2. It exposes explicit SQL, connection configuration and native runtime capabilities. It adds FFI and Dart build-hook dependencies, including native asset and download tooling. See the [version history](https://pub.dev/packages/sqlite3/versions) and [build hooks](https://pub.dev/documentation/sqlite3/latest/topics/hook-topic.html). |
| Drift | Provides typed queries, migrations, reactive streams and a native SQLite executor. The two-table schema and explicit CRUD do not need its query layer or usual code generation. See [Drift's platform support](https://drift.simonbinder.eu/platforms/). |
| sqflite | Provides Flutter-oriented async transactions and batches. Its standard Android backend uses the OS SQLite version. Desktop and Linux tests use a separate FFI implementation. An all-FFI sqflite plugin is also available, with another package layer over the same bundled SQLite. See [sqflite's platform setup](https://pub.dev/packages/sqflite#getting-started). |
| Serialized files or native search indexes | Serialized files leave durable updates and querying to application code. OS-specific indexes differ in query semantics and coverage of Android SAF documents. |

Use the Flutter team's BSD-3-Clause `path_provider` 2.1.6 for the application-support directory. Its federated implementations bring platform utilities, including JNI for Android's app directory and an Objective-C binding for Apple platforms. The SQLite graph includes tooling for the native build hook and dependencies shared with the package's web support. Seekspan directly depends on the two packages above and uses standard SQLite without an encryption variant or a separate native-library packaging plugin. [Path provider](https://pub.dev/packages/path_provider)

The Dart hook downloads checksum-verified, prebuilt SQLite code assets from the package's GitHub Releases and bundles the selected target library. Upstream publishes Windows x64, Android ARM64 and Linux x64 builds. The Ubuntu 24.04 x64 CI job can run host SQLite tests with its existing pinned Flutter version and GitHub Releases access on a cold cache. It needs no system SQLite package. [Platform list](https://pub.dev/packages/sqlite3/versions/3.9.3) · [Release asset verification](https://pub.dev/documentation/sqlite3/latest/topics/hook-topic.html#supply-chain-security)

## Migration and durability

The worker checks `PRAGMA user_version` before accepting requests. An empty version-0 database receives both strict tables and the pagination index. Upgrades run under `BEGIN IMMEDIATE` and advance the version in the same transaction. Unsupported newer schemas and populated unversioned databases are rejected. Startup errors preserve the existing database and surface a structured error.

Every connection enables and verifies foreign keys, sets a three-second busy timeout, and requests WAL after schema validation. WAL supports concurrent readers and a writer for future separate connections. The service reports the journal mode SQLite selected and accepts durable on-disk rollback modes if returned. It uses `synchronous=FULL` for power-loss durability where the storage honors flushes, at the cost of additional write synchronization. Batching groups writes into one commit. [SQLite PRAGMAs](https://www.sqlite.org/pragma.html)

The worker reports `sqlite_version()` and probes FTS5 by creating a temporary virtual table, inserting and matching a synthetic term, then dropping the table. If the engine reports that the FTS5 module is missing, the database opens with the capability disabled. A search milestone can build on ordinary tables, then evaluate FTS5 against literal query semantics on both target platforms. Bound `LIKE` and `MATCH` operands still require explicit handling of pattern and query syntax. [SQLite FTS5](https://www.sqlite.org/fts5.html)

## Validation

The on-disk suite covers constraints, rollback, reopen, version rejection, worker lifecycle and runtime FTS5 detection. Before shipping filename search, check literal queries on mixed case, Unicode, punctuation, wildcard characters and files without extensions. Before shipping refresh, interrupt it, retry a partial scan and remove a root while scanning. Use the [testing plan](../TESTING.md) for native runtime checks and benchmarks.
