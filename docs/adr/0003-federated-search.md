# ADR 0003 — Federate search across online peers

**Status** — Accepted for live search. [ADR 0011](0011-live-federated-search.md) details the implementation.

## Context

A device knows which of its roots are accessible and which peers may search them. The user wants to find a file while both apps are running on the same reachable LAN. Copying catalogs between devices introduces additional privacy and freshness concerns.

## Alternatives

- A central catalog would simplify lookup but introduce a service dependency and another holder of filenames.
- Replicating indexes between trusted devices would allow offline peer search but require synchronization, deletion propagation and rules for stale search results.

## Decision

Search the local index and query authorized online peers concurrently with bounded concurrency and a deadline. Each peer searches only its own currently shared scope. Return bounded result metadata with an opaque file ID. The origin associates each match with the authenticated source and keeps remote results transient.

## Rationale

The source can apply its current grants to every lookup. Discovery and search require no central account or server. A later retrieval can resolve the selected ID at its owner without transmitting its path or SAF locator.

## Consequences

The remote device must be reachable and running. It learns the terms sent to it. A timeout can produce a partial result set, so the UI must distinguish a peer that found zero matches from one that failed to answer. Two files with the same name may be different results.

## Validation requirements

Test both Windows-to-Android and Android-to-Windows search. Include an offline peer, overlapping filenames, stale responses after a new query, and grants changed between search and retrieval. Verify that local results survive a timeout and that a revoked peer cannot obtain further metadata. Measure remote search p95 under a documented LAN configuration using the [benchmark plan](../TESTING.md).
