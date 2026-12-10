# ADR 0002 — Keep a local SQLite metadata index

**Status** — Proposed for v0.1.0. Binding, schema and FTS5 strategy await review.

## Context

An owner must be able to search after restart, including when peers are offline. A cancelled scan or an inaccessible subtree must not turn a partial enumeration into a mass deletion.

## Alternatives

- A serialized list or in-memory map is simple for a demonstration. It shifts durable updates, crash recovery and query indexing into application code.
- Platform search indexes offer native integration but differ in query behavior and coverage of user-granted Android documents.

## Decision

Use a private SQLite database per device for root records and file metadata. Publish each root's refresh transactionally. Provide filename and extension search over ordinary tables with bound parameters. Evaluate an optional FTS5 filename index only after checking availability in both shipped binaries and comparing match semantics. [SQLite FTS5 documentation](https://www.sqlite.org/fts5.html)

## Rationale

Transactions can make a refreshed root visible as a consistent unit. Columns for the opaque file ID, root ID, private locator, filename and available metadata allow the owner to resolve each result. A portable baseline lets search work on a build without FTS5.

## Consequences

Choose normalization and escaping rules explicitly. A bound string used in `LIKE` or `MATCH` can still carry pattern or query syntax. Keep the baseline and any optional filename index synchronized on update, deletion and permission loss. Treat the database and its temporary files as sensitive local metadata.

## Validation requirements

Check literal queries on mixed case, Unicode, punctuation, wildcard characters and files without extensions. Compare results with FTS5 enabled and disabled. Interrupt a refresh, retry a partial scan and withdraw a root while scanning. Verify consistent visible rows and benchmark a 100,000-file Windows index using the [measurement plan](../TESTING.md). Review migrations and rollback behavior before persisting a stable schema.
