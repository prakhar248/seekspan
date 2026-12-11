# Changelog

## Unreleased

### Added

- Seekspan application shell with five destinations, a desktop navigation rail and a mobile navigation bar.
- Material 3 light and dark themes with an in-session System, Light or Dark appearance setting.
- Search preview and placeholder states for devices, indexed folders and transfers.
- Widget tests for startup, navigation, responsive resizing, appearance and larger text.
- Version 1 local SQLite schema with async root and file repositories, bounded pagination, and transactional metadata batches on a dedicated worker isolate.
- Runtime SQLite version and FTS5 capability reporting plus on-disk database tests for integrity, rollback, reopen and worker failure.
- Android backup rules that exclude the private database and its SQLite sidecar files.

### Documentation

- Defined the v0.1.0 acceptance criteria and the planned releases through v1.0.0.
- Documented the local index implementation and the proposed federated search, peer protocol and security boundaries in four architecture decision records.
- Added repository guidance, private reporting instructions and a test plan with reproducible benchmark criteria.

### Existing baseline

- The initial commit (`308064d`) contains the Flutter counter application, Windows and Android project files and a counter widget test.
