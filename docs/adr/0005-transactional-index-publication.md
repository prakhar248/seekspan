# ADR 0005 — Stage a refresh and publish one root atomically

**Status** — Implemented for local indexing.

## Decision

Keep `files` as the published table so v1 readers, pagination and file identities continue to work. A generation pointer would make switching generations inexpensive but would require new reader predicates, stable identity mapping and garbage collection of older generations. Staging moves the reconciliation cost to one writer transaction and keeps readers simple.

Schema v2 adds a nullable SAF owner to registered roots, one durable row per run and a strict staging table keyed by (run ID, exact locator). The partial unique index permits one running row per database. Foreign keys cascade on metadata removal. All schema changes and the version bump share the existing migration transaction. Migration preserves v1 IDs and timestamps. A failed DDL statement rolls back the upgrade. The worker rejects newer schemas.

## Protocol and visibility

1. Reserve one local operation slot. Global serialization bounds memory and suits Android's single native session. Other registrations, removals and refreshes report busy immediately. Refreshes on different roots follow the same rule. The worker lock excludes another service or process using this database.
2. Verify the registration and current access. Insert a randomly identified running row. Listen to the scanner and await each prepared, transactionally staged batch before resuming. Both production scanners pull up to 32 traversal steps at a time. The database batch limit is 500. The indexing request can wait for one of the 64 worker slots. Native traversal can finish an outstanding pull while a caller pauses.
3. Require consistent counts, a visited root, zero reported errors, valid observations and a complete terminal summary. Duplicate locators fail the staging primary key. Policy skips such as protected directories can coexist with a complete scan of eligible entries. Revalidate root access. Cancellation accepted before the publishing phase ends the run without changing published metadata.
4. Close the cancellation window **before submitting publication**. Within one `BEGIN IMMEDIATE`, check the run and staged count, count matches, upsert new and changed observations, delete root-local rows absent from staging, advance the root success timestamp, and record success and its counts. The terminal status trigger deletes staging inside this transaction. An empty complete run removes the root's previous rows. Other roots keep their rows.
5. SQLite COMMIT makes the changes durable according to the configured journal and storage flush guarantees. Cancellation during admission or execution of this final request waits for the result. After a reply failure, read the durable run row first. A committed result can be returned even if the connection has become read-only. If the run is still active, conditionally record failure and reread its outcome. Reopen a failed worker's database if possible. An unreadable outcome returns `unresolved`; retry `IndexRunRepository.lookup(runId)` after the next successful open. Terminal run records remain until root removal.

Matching uses exact root and locator. Changes to name, extension, display path, size, modification time or MIME are substantive. SQL row-value `IS` compares NULL safely. An unchanged row keeps its ID and file timestamp. The root timestamp records the latest successful coverage. A locator-changing rename normally gives a removal and an insertion. An overlapping registration keeps independent rows and IDs. Exact duplicate registrations are rejected, except that reselecting an ownerless v1 SAF registration binds the new claim in place.

## Failure, recovery and lifecycle

A lost grant, incomplete subtree, inconsistent summary, cancellation, duplicate observation or write failure prevents publication. A terminal transition removes staged rows. SQLite rolls a failed publication transaction back before an unsuccessful status is recorded. If cleanup itself cannot write, the failed run may occupy the slot until restart. On open the worker acquires exclusive SQLite ownership before marking remaining running rows interrupted. Successful rows are untouched, and repeated recovery is idempotent. No heartbeat, timeout-based takeover or second live database connection is needed.

Disposal stops accepting work and waits for any accepted registration, scanner cleanup or publication to finish. A blocked native query or synchronous filesystem call can delay cancellation. Direct application writes must go through the coordinator while indexing. The low-level repositories remain available to existing callers. A SQLite trigger also rejects direct deletion of a root with an active run.

## Authorization and storage

Windows reopens the selected directory and all protected paths with the traversal's native checks. The production factory includes support, cache, the database parent and caller-specified private locations. The Windows root record captures an explicit local selection. Android asks the picker for read access under a fresh owner. Its live check requires both that owner's claim and OS persisted read. The scanner independently validates the tree and leases access. The [SAF recovery protocol](../ARCHITECTURE.md#android-permission-recovery) extends that same operation slot to a native write-ahead intent. Save the fresh ownership claim and intent before taking persisted access. Record removal before deleting metadata. Use a complete, scoped SQLite lookup to choose retention or compensation. A lost response alone never authorizes release. Pending cleanup can be replayed on open or retried from Index. The OS and SQLite remain separate durability domains.

A blanket sweep of unregistered grants could drop unknown or legacy permissions. A new SQLite operation table would need a migration and another handoff after picker selection. Keeping one intent in the ownership ledger lets the worker record prior ownership and the operation in one commit. This relies on one active lifecycle operation, one private database path and one cooperating application process. Revisit it before introducing multiple writers or processes.

Traversal observes a changing filesystem. The final access check and SQLite commit have an unavoidable race. Future sharing and retrieval require independent authorization and fresh identity checks.

Staging uses disk proportional to one root's metadata. The WAL may grow by the changed data and index pages during publication. Reusable free pages and checkpointed WAL capacity can keep the on-disk high-water mark above live data size. Staging writes bound Dart memory, but the publication transaction occupies the single database worker, delaying reads and other requests. See [measured timings](../TESTING.md#transactional-indexing).
