# Changelog

## Unreleased

### Fixed

- Android now records pending SAF operations before acquiring access or removing a registration. Startup and **Retry check** verify SQLite ownership before cleanup. Committed removals clear search results even when release is delayed. Missing read grants leave published metadata searchable. Schema v3 is unchanged.

### Added

- Devices can create and show a persistent local P-256 fingerprint on demand. Windows uses current-user DPAPI and Android uses Keystore-protected internal storage. The production app remains offline and schema v3 is unchanged.
- An isolated test harness supports transient mDNS/DNS-SD discovery, manual IPv4 endpoints and bounded HTTPS ping over mutually authenticated TLS 1.3 with explicitly provisioned synthetic certificates. Verified both directions on Windows and Android. Pairing, remote queries and transfers remain planned.

- Production local Index and Search screens on Windows and Android. Added explicit native folder selection, automatic first indexing, progress and pre-publication cancellation, manual refresh, confirmed removal and restored folder state. Search uses debounced literal queries, folder and extension filters, lazy ranked results, keyset pagination and local history warnings.

- Local filename search over published metadata with literal matching, extension and root filters, deterministic relevance and bounded pages. Schema v3 builds its filename index for existing catalogs. Added query benchmarks and native Windows and SAF search checks.

- Transactional indexing for manually authorized Windows and Android roots. Schema v2 stages metadata per run, preserves matching file IDs, reconciles deletions on complete refresh, and recovers abandoned attempts. Added crash, reconciliation and device harnesses and an end-to-end Windows benchmark.

- Standalone Android SAF tree authorization and metadata scanning with persisted read-grant ownership, bounded pulls, cancellation and partial-coverage reporting. Added a synthetic device harness, Kotlin instrumentation tests and Dart channel tests.

- Seekspan application shell with five destinations, a desktop navigation rail and a mobile navigation bar.
- Material 3 light and dark themes with an in-session System, Light or Dark appearance setting.
- Search preview and placeholder states for devices, indexed folders and transfers.
- Widget tests for startup, navigation, responsive resizing, appearance and larger text.
- Version 1 local SQLite schema with async root and file repositories, bounded pagination, and transactional metadata batches on a dedicated worker isolate.
- Runtime SQLite version and FTS5 capability reporting plus on-disk database tests for integrity, rollback, reopen and worker failure.
- Android backup rules that exclude the private database and its SQLite sidecar files.
- Windows scanner library for one authorized local NTFS root. It streams metadata with backpressure, supports cancellation and reports partial coverage. Native fixture tests and a synthetic benchmark exercise the standalone scanner.
- The Windows application scanner factory automatically excludes Seekspan's standard support and cache directories, including the default SQLite database and sidecars.

### Documentation

- Defined the v0.1.0 acceptance criteria and the planned releases through v1.0.0.
- Documented the local index implementation and the proposed federated search, peer protocol and security boundaries in four architecture decision records.
- Added repository guidance, private reporting instructions and a test plan with reproducible benchmark criteria.

### Existing baseline

- The initial commit (`308064d`) contains the Flutter counter application, Windows and Android project files and a counter widget test.
