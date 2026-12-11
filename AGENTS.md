# Working on Seekspan

These instructions apply throughout the repository.

The responsive Flutter application shell and local SQLite metadata foundation are implemented. The shell includes navigation, appearance settings and placeholder feature screens. The SQLite layer owns its connection in a worker isolate and provides schema migrations, async repositories and transactional batches. Folder selection, scanning, search, peer discovery, pairing and transfers are planned. See the [architecture](docs/ARCHITECTURE.md#local-index-foundation), [SQLite ADR](docs/adr/0002-use-sqlite.md) and [testing plan](docs/TESTING.md).

- Start with `git status --short --branch`, the [MVP scope](docs/MVP.md) and the files involved. Preserve existing user changes.
- Work in milestones with a demonstrable outcome. Keep diffs focused. Review proposed packages, native capabilities and protocol changes against the relevant ADR before relying on them. Record the reasoning and platform evidence when a decision changes.
- Keep search, indexing and access rules in shared Dart where practical. Hide native file operations behind a small interface. Represent Windows locators and Android SAF document URIs explicitly. Exercise file operations on both platforms.
- Enumerate only user-authorized roots. Keep traversal, database work, hashing and bulk I/O off the UI thread. Use bounded work queues and parameterized SQL. Cover inaccessible subtrees and interrupted refreshes with tests.
- Treat discovery as untrusted. Authenticate the peer, check its current share grant and resolve opaque file IDs locally before returning metadata or bytes. Keep keys in platform-protected storage. Use maintained cryptographic and TLS implementations.
- Stream transfers with cancellation and bounded memory. Verify stream completion, the length when known, and the SHA-256 digest before reporting success. Clean up incomplete output. Exclude locators, filenames, query text and credentials from routine diagnostics. Use synthetic fixtures and keep credentials, signing keys and personal files out of Git.
- Run `dart format` on changed Dart files, `flutter analyze` and relevant `flutter test` suites for application changes. Exercise native boundaries on their actual platforms. Follow the [test plan](docs/TESTING.md) for failure cases and performance claims.
- Update affected docs and the unreleased changelog with behavior changes. Label proposals and unmeasured targets explicitly. Before handoff, review the diff, run `git diff --check`, and inspect untracked files with `git status --short --untracked-files=all`. When a commit is requested, give each coherent milestone a descriptive commit.
