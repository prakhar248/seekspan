# Changelog

## Unreleased

- Added opt-in offline English image recognition on Windows x64 and Android ARM64, searchable through the existing local and live peer results. Schema 7 adds resumable work, a trigram FTS5 index and separate per-peer image text consent. Update both apps before using extended searches.
- Added progress, pause, retry, rebuild and removal in Settings, in-memory Tesseract packaging, synthetic native fixtures and a Windows benchmark.

- Applied the Seekspan search-and-connection mark to launcher icons, startup, desktop navigation, onboarding, About and the README.

- Refined the light and dark interface with illustrated onboarding, direct setup actions, clearer file sources and device cards.

- Added a skippable local introduction with Settings replay. Renamed Index to My folders and clarified search sources, scan progress and transfer recovery.
- Made QR pairing the first option in Devices. Kept explicit network consent and both full comparisons. Moved manual controls into Advanced and explained separate search and download permissions. [Short-code verification](docs/QR_SHORT_CODE_PROPOSAL.md) remains a proposal.

- Added offline privacy, version, repository and license information in Settings. Clarified first use, networking, download destinations, cancellation, progress and retry. Standardized the displayed name as Seekspan.
- Added the [internal packaging procedure](docs/INTERNAL_RELEASE.md), portable ZIP instructions, Android checks, SHA-256 sums and a review-only [icon proposal](docs/brand/seekspan-proposal.svg). Version and production icons are unchanged.

- Fixed a transfer interruption when search takes the authorization slot again before a waiting send resumes. All waits share the original 250 ms limit and the sender still needs its own fresh check.
- Retain local transfer failure categories, peak operation times and progress gaps. Added regressions for contention, withdrawal, shutdown, cleanup, migration and repeated LAN cycles.
- Extended CI formatting to tool scripts. Added [dependency notices](THIRD_PARTY_NOTICES.md), [supplemental license texts](THIRD_PARTY_LICENSES.txt) and [physical load measurements](docs/TESTING.md#release-closure).

- Bounded Android read-grant sampling during retrieval. Revalidate stalled sends and wait briefly for a competing search check without reusing another request’s authority.
- Explain older Windows index entries that require a refresh. Show the folder ID, last index time and capability together before granting access. Surface unconfirmed storage cleanup separately from publication.
- Enforce the Pub lock in CI and pin the Gradle distribution checksum. Added [audit evidence](docs/SECURITY_AUDIT.md) and [release gates](docs/RELEASE_READINESS.md).

### Verified retrieval

- Added explicit remote Download, live transfer status, cancellation, retry and verified local saves over the existing pinned connection. The source requires current search and retrieval grants. See [usage](README.md#download-a-verified-copy).
- Added native NTFS handle and Android SAF adapters. Transfers on Android require API 29 or newer. Schema 6 preserves existing metadata, grants and trust. Refresh older Windows publications to capture identity evidence. Update both peers for the optional retrieval reference. No package changes.
- Added native, fault injection, loopback authorization, migration and UI coverage. See [test results](docs/TESTING.md#verified-retrieval).

### Live federated search

- Added explicit local, all-device and single-device scopes, source labels, independent outcomes and bounded paging. Search starts locally. See the [two-device instructions](README.md#search-across-devices).
- Added a pinned, trusted-only filename operation. It enforces directional grants and live storage checks before querying and again before disclosure. Only opaque IDs, filenames, sizes and modification times leave the source as results. That milestone introduced no schema or dependency changes.
- Added protocol, SQLite, loopback TLS race, controller and responsive UI tests and a repeatable [benchmark](docs/TESTING.md#live-federated-search).

### Folder permissions

- Added offline, directional sharing controls for each trusted device. Search and retrieval start off. Retrieval requires search and separate consent. The editor shows local availability and explains overlapping registrations.
- Migrated SQLite to v5 without importing any permissions. Peer revocation and root removal delete associated grants. A lost local read suspends access while preserving local history.
- Added live connection-bound decisions and bounded internal filename queries with authorization before ranking and pagination. No remote search or transfer route was added. See [ADR 0010](docs/adr/0010-peer-root-sharing.md) and [validation](docs/TESTING.md#folder-sharing).

### Pairing milestones completed

- Completed secure device pairing, persistent trust and revocation, and QR pairing between Windows and Android. The security review led to the deadline, socket, camera and revocation fixes below.
- The operator paired a Windows laptop and OnePlus Nord 4 through the isolated release apps using the phone camera. See [physical acceptance and remaining checks](docs/TESTING.md#qr-pairing).

### Fixed

- Rapid QR refresh now retries a briefly occupied UDP port on Linux as well as Windows and Android. The socket remains exclusive.
- QR pairing caps elapsed time at issuance and keeps expired invitations invalid after clock rollback. A camera error during binding can no longer attach a preview observer after cleanup.

- Revocation now verifies an existing tombstone when SQLite reports no update. An ignored write keeps the peer blocked for retry.

- Android now records pending SAF operations before acquiring access or removing a registration. Startup and **Retry check** verify SQLite ownership before cleanup. Committed removals clear search results even when release is delayed. Missing read grants leave published metadata searchable. The recovery change itself required no schema change.

### Added

- Windows can display a five-minute invitation. Android can scan it offline using the rear camera. Both devices still require full fingerprint verification and approval. This uses the same trust registry and connection check as manual pairing. No sharing grant or database migration is added. See [ADR 0009](docs/adr/0009-qr-pairing.md).

- Production Devices pairing with directed public identity exchange, two full-fingerprint approvals, exact mutual TLS pins, connection checks, bounded reconciliation and confirmed offline revocation. Schema v4 preserves the local index and adds public certificate and peer trust tables. Pairing grants zero file or metadata access.
- Session-only private networking with ephemeral discovery, manual addresses and cleanup on hide or shutdown. Android now declares Internet and Wi-Fi multicast permissions for the selected LAN services. No background service or new dependency.

- Devices can create and show a persistent local P-256 fingerprint on demand. Windows uses current-user DPAPI and Android uses Keystore-protected internal storage. Showing the fingerprint keeps networking off.
- An isolated test harness supports transient mDNS/DNS-SD discovery, manual IPv4 endpoints and bounded HTTPS ping over mutually authenticated TLS 1.3 with explicitly provisioned synthetic certificates. Verified both directions on Windows and Android. Synthetic provisioning remains isolated.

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
