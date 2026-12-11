# Testing and benchmarks

The seven application shell widget tests cover startup, navigation, responsive resizing, appearance, empty states and large-text layouts. The 23 database tests in `test/database_test.dart` run the real worker and native SQLite against fresh on-disk files with synthetic metadata. Coverage includes schema initialization and rejection, foreign keys and cascading metadata deletion, Unicode and nullable metadata, stable IDs, concurrent requests, close and reopen, bounded paging, transactional rollback and the FTS5 capability probe.

From the repository root, run `flutter pub get`, `dart format --output=none --set-exit-if-changed lib test`, `flutter analyze --no-pub` and `flutter test --no-pub`. On Windows, Flutter needs permission to create plugin links on a fresh checkout or after a plugin change. Developer Mode provides this for a regular development shell. A shell with explicit symlink privileges also works. Flutter generates the links under the ignored `windows/flutter/ephemeral/` directory. Use `flutter test --no-pub test/database_test.dart` to run the database suite by itself.

For a native smoke test, use a temporary Flutter entry point on the target platform to resolve application support, create a dedicated synthetic fixture database there, write a root, close and reopen, confirm persistence, and record the SQLite version and FTS5 capability. A successful Windows or Android build only verifies compilation and packaging. Give the Android smoke build a separate application ID, exercise the default database path, and remove the temporary app and entry point after collecting the results.

The Windows x64 milestone smoke test loaded SQLite 3.54.1 in WAL mode, passed the FTS5 probe, and recovered its synthetic root after close and reopen. On a OnePlus Nord 4 running Android 16 (API 36, ARM64), the isolated smoke app loaded SQLite 3.54.1, initialized schema 1 in WAL mode, and passed the FTS5 probe. A synthetic root and file persisted after close and reopen. ADB confirmed the database was under the app's internal files directory and confirmed removal of the smoke package.

The packaged Android manifest and both XML resources were checked for the database, WAL, shared-memory and rollback-journal exclusions in legacy backup, cloud backup and device transfer. This check did not exercise an actual backup or transfer.

## Windows scanner fixtures

Run `flutter test test/file_scanner_test.dart test/windows_file_scanner_test.dart --reporter expanded`. The adapter suite uses a fresh NTFS temp directory for each test. It covers metadata and filename rules, empty and deep trees, failed roots, private directories and hard links, hidden and offline attributes, path rejection, cancellation, backpressure and repeat scans. The ACL test uses an actual temporary NTFS deny rule and restores it at teardown. The removal and replacement tests change entries after the worker has read a native directory page and before it opens the affected entries. The junction fixtures cover an escape, a cycle, junction ancestry and replacement during traversal. The offline attribute fixture exercises the exclusion policy without a real cloud provider.

The Windows-only suite is skipped on other hosts. The shared suite there checks that the adapter reports unsupported platform without loading Windows DLLs. The Windows symlink fixture reports a skip if the OS denies creation. The application-factory regression replaces the storage provider with synthetic paths, opens the actual default SQLite database there and checks that the scanner excludes it and the synthetic app cache without optional paths. Native scanner tests run the adapter on Windows, whereas Flutter Windows and Android build commands check application compilation and packaging.

## Android SAF validation

Run `flutter test test/android_file_scanner_test.dart` on any Flutter test host. These tests use a controlled MethodChannel messenger for picker replies, errors, pause, cancellation races, overlap, malformed payloads and single terminal delivery. They exercise the Dart adapter without Android.

`SafStorageTest` uses AndroidJUnitRunner on a device or emulator. Its eight instrumentation tests use real Android cursors, document URI builders and cancellation signals, controlled query results and an injected grant backend. They exercise empty, deleted and nested trees, nullable fields, zero sizes, partial and virtual documents, malformed rows, repeated IDs, depth limits, failed/loading cursors, revocation, grant sharing, cancellation and cursor/lease cleanup. The host Flutter suite cannot run these tests. A separate emulator job running `:app:connectedDebugAndroidTest` would automate them. The existing Ubuntu Flutter job keeps its current responsibilities. AndroidX test runner and JUnit are instrumentation-only dependencies.

### Repeating the picker smoke test

Use an isolated package and a fresh disposable folder named `Documents/SeekspanSafFixture36` on primary shared storage. Create a three-byte `same.bin`, a four-byte `nested/same.bin`, an empty `nested/雪.TXT` and a `bench` directory containing at least 97 generated empty files. The harness only scans the exact fixture locator. The hardcoded picker hint and fixture identity are test data specific to ExternalStorageProvider. Production code never derives document IDs from relative paths.

Resolve Flutter packages first. On a physical device with Seekspan installed, build the alternate entry point with a temporary Gradle init script outside the project. This keeps the production package and its existing grants separate. For example, save the following as `fixture.gradle` in a temporary directory.

```groovy
allprojects {
    plugins.withId("com.android.application") {
        androidComponents.finalizeDsl { dsl ->
            dsl.defaultConfig.applicationId = "com.seekspan.safsmoke.fixture36"
        }
    }
}
```

From `android/`, run the Gradle wrapper with `--init-script <path-to-fixture.gradle> "-Ptarget=tool/saf_smoke.dart" "-Ptarget-platform=android-arm64" :app:assembleDebug :app:assembleDebugAndroidTest`. Verify both package IDs in the APK output metadata before installing them. Launch the fixture activity and tap **Authorize fixture**. Cancel once to exercise picker cancellation, then choose only the synthetic directory. Tap **Verify fixture**, then **Cancel scan**. Force-stop and reopen the fixture app. Verify again before using **Release fixture**. Confirm that read access is absent. For an automated replay after manual authorization, launch the fixture activity in a fresh process with `--esal dart_entrypoint_args replay-fixture`. This variant scans, cancels, releases and attempts a scan after release. It logs only fixed status codes, counts and elapsed time. Uninstall both disposable packages and remove only the generated fixture after testing.

### OnePlus Nord 4 results, 2026-12-11

The integration run passed all eight Kotlin instrumentation tests on the phone. On Windows x64, dependency resolution, Dart formatting, Flutter analysis and the full Flutter test command passed (67 tests, two skips). The non-Windows platform check was inapplicable and Windows denied symlink creation for one fixture. Both the Windows x64 and Android ARM64 release builds succeeded. The Ubuntu workflow was inspected but was not executed for this uncommitted local change.

The connected CPH2661 ran Android 16, API 36, arm64-v8a. The owner selected the synthetic tree in the system picker. The isolated debug app confirmed a persisted read, verified distinct tree-scoped URI locators for duplicate names, nested relative paths, the Unicode zero-byte file and its lowercase extension. A scan cancelled after a batch returned cancelled. A cold process restart rescanned the same 100 files in 211 ms without prompting. The sorted filename, size and modification-time fingerprint of the 100 fixture files matched before and after scanning and cancellation. After explicit release, the OS reported no persisted read and a fresh scan returned rootFailed/accessDenied. The earlier SQLite runtime, persistence and FTS5 evidence above is from a separate milestone.

| Files | Scan wall time | Fixture preparation outside timer |
| ---: | ---: | --- |
| 100 | 203 ms | Initial creation measured separately from traversal; no dedicated creation timing recorded. |
| 1,000 | 2,482 ms | Adding 900 empty files took 8.013 s. |
| 10,000 | 36,522 ms | Adding 9,000 empty files took 97.549 s. |

These are individual debug observations using the system ExternalStorageProvider on primary shared storage. Each tree contained the same three named fixtures and flat generated siblings under `bench`. The Dart stopwatch covers subscription through terminal delivery, including channel decoding and collecting observations. Fixture creation, picker interaction and final assertions are outside the timer. The 10,000-file replay ran in a fresh process with the phone locked. Cache state and thermal conditions were uncontrolled. Release performance, removable storage, alternate OEMs, recreation during a live picker and actual device-wide permission revocation during a query remain unmeasured.

## Windows scanner benchmark

Run `dart run tool/benchmark_windows_scan.dart` on Windows with an NTFS temp directory. Pass positive file counts to override the default 1,000, 10,000 and 100,000. The harness creates zero-byte files with five repeating suffixes, up to 100 files per bucket and 100 buckets per group. File creation is timed separately. It consumes and counts observations without retaining them, verifies the final summary and reports three scans per size. The first run follows fixture creation and subsequent runs reuse the tree. It does not control filesystem caches or measure peak memory. These timings cover the scanner through batch delivery and cleanup.

The Windows x64 development run used Windows 11 Home build 26300, a Core i5-12450H with 12 logical processors, approximately 16 GB RAM, local NTFS and Dart 3.14.2 JIT. All nine runs completed with the expected file counts. These are post-creation observations with uncontrolled caches.

| Files | Fixture setup | Scan elapsed in run order | Files per second in run order |
| ---: | ---: | --- | --- |
| 1,000 | 0.252 s | 0.096 s, 0.058 s, 0.044 s | 10,452, 17,381, 22,755 |
| 10,000 | 2.830 s | 0.592 s, 0.393 s, 0.591 s | 16,885, 25,464, 16,929 |
| 100,000 | 26.149 s | 6.302 s, 6.052 s, 6.687 s | 15,867, 16,524, 14,955 |

## Tests to add with each feature

| Layer | Cases and expected behavior |
| --- | --- |
| Shared Dart unit tests | Exercise filename and final-extension matching with the agreed normalization, literal punctuation and same-named files. Check deterministic aggregation by device and file ID, peer deadlines, cancellation and continued local results after a remote failure. |
| SQLite integration | Cover completed and interrupted refresh transactions, verified removals and unreadable subtrees. Accessible siblings should remain searchable after a refresh with gaps. Known stale rows must be excluded from both local and remote results, and peer results must respect each root's current grants. Run the basic search suite with FTS5 unavailable and repeat it with FTS5 enabled if that backend is adopted. |
| Platform integration | On Windows exercise deep directory trees, denied reads, reparse points and a file renamed between discovery and open. On a physical Android device select a SAF tree, restart with a persisted grant, revoke the grant and retry. Include a provider that omits size metadata. Check each adapter resolves a local locator only in the currently authorized tree. |
| Trust and protocol | Pair only after verifying identities on both devices. Test untrusted advertisements, identity mismatch, expired or reused pairing attempts, unknown versions, malformed requests and oversized messages. Enforce current trust and sharing policy on each request, including after a root, grant or peer is revoked. |
| Transfer integration | With independently hashed fixture bytes, verify streamed retrieval in each direction. Cover unknown size, cancellation, peer disconnection, truncated input, checksum mismatch, full storage, destination errors and trust revocation during a stream. Require a complete framed response, a matching final SHA-256 digest and a successful destination write before showing completion. Existing destination data survives failures. |
| Flutter widget tests | Exercise root selection cancellation, refresh progress, local and remote result attribution, timeouts, transfer progress with known and unknown totals, cancellation and visible errors. Drive the UI with deterministic service fakes. |
| Two-device acceptance | Run the [MVP scenarios](MVP.md) on Windows x64 and a physical Android 16 ARM64 device. Repeat discovery with multicast unavailable and a reachable manually entered address. Use both devices as requester and source. |

Use synthetic, disposable directory trees, throwaway device identities and test-only destinations. Keep private keys, traces containing personal filenames and local absolute paths out of version control. See the [threat model](THREAT_MODEL.md) for the trust boundaries to exercise.

The [CI workflow](../.github/workflows/ci.yml) runs on pushes to `main`, pull requests targeting `main` and manual dispatches from the GitHub Actions tab. It uses Flutter 3.50.2 stable on Ubuntu 24.04 x64 to resolve dependencies, verify Dart formatting in `lib` and `test`, analyze the project and run Flutter tests. On a cold cache the SQLite build hook needs GitHub Releases access to fetch the verified Linux x64 library. The default configuration needs no system SQLite package or workflow changes. Windows and Android builds and the physical two-device LAN run are separate validation steps.

## Reproducible benchmark setup

1. Record the commit, build mode, Flutter/Dart and SQLite versions, query backend, device models, OS builds, CPU, RAM and storage. Use release builds on physical devices for latency and transfer measurements. Use a separate diagnostic run for detailed instrumentation when it adds overhead.
2. Generate a seeded fixture tree and query list. Record the seed, generator version, file count, depth, extension distribution, repeated names and expected result IDs. Include rare and common substrings, extension-only matches, combined filters and misses. Keep a fixed response limit and record the amount of truncation for common queries. Confirm correctness against expected matches before timing.
3. For the healthy LAN baseline use a dedicated or idle reachable LAN with both apps open, peer trust established and no competing transfers. Record link type, measured round-trip latency, packet loss, peer count and index size on each device. Report degraded-link or concurrent-workload runs separately.
4. Use a monotonic clock on the origin device. For a proposed steady-state run, execute 30 untimed queries, then at least 200 timed queries in seeded order. Repeat three times per platform, direction and backend. Report p50 and nearest-rank p95 per run, sample counts, errors and timeouts. Measure first query after process restart separately and record whether OS caches were controlled. A timeout counts as a failed query and cannot qualify as a fast empty response.

## Engineering targets and evidence

All thresholds below are proposed targets. Keep raw timings, anonymized workload descriptions, fixture hashes and the build identifier with any published result.

| Target | Validation method |
| --- | --- |
| At least 100,000 indexed files on Windows | Create at least 100,000 accessible fixture files under an authorized tree. Run a fresh full scan, reopen the database and reconcile the full set against the generator manifest. Record elapsed indexing time, database size, skipped files and peak process memory. Repeat a manual refresh with known additions, renames and removals and check the resulting set. |
| Local search p95 below 100 ms | In the foreground, measure from dispatch of an already-formed query to availability of its bounded local result set in the application. Include database access, decoding and mapping. Run the mixed query workload on the 100,000-file Windows index and on a documented Android corpus. Report each device and corpus size separately. Record UI debounce and rendering separately if measured. |
| Remote search p95 below 500 ms on a healthy LAN | With one authorized, online peer and an established authenticated connection, time from origin dispatch until its validated remote result set is available in the aggregate. Include serialization, round trip, peer search, decoding and merge. Run in both directions and record response sizes. Separate first-connection setup and multi-peer tests from the steady-state runs. Show failed and incomplete requests alongside percentiles. |
| Stream files larger than 1 GB | Generate a fixture of 1,200,000,000 bytes and another at twice that size. Record exact lengths and independent SHA-256 digests. Pull each in both directions. Sample both processes' memory from idle through completion at a fixed interval, log peak RAM and configured buffer sizes, and verify lengths and hashes at the destination. Use allocation profiling or code inspection to confirm bounded buffering as file size grows. Repeat with cancellation and connection loss and inspect cleanup. |
| At least 80% line coverage of core logic | Define and version the source-file list for scanning orchestration, indexing, search, trust policy, request validation, aggregation and transfer state as they land. Run `flutter test --no-pub --coverage` for Dart tests and inspect `coverage/lcov.info`. Include files the tests never load in the executable-line denominator. Divide covered executable lines by all executable lines in scope. Publish the file list, exclusions and totals. If any core logic moves to native code, include that code with native coverage tooling and report the per-language breakdown. |
| Zero required centralized infrastructure cost | On a LAN with WAN disconnected, start both installed apps with fresh local identities, pair, index, search and transfer in both directions. Inventory required runtime endpoints, accounts, hosted services and fees. Verify each step succeeds using only the two devices and the LAN, with no paid service configured. Record hardware, development and optional distribution costs separately from required centralized runtime cost. |

Before reporting a threshold as met, identify the device, dataset, backend and measurement interval it applies to. Keep cold-start, failure and multiple-peer results visible alongside the baseline so the numbers can be reproduced and interpreted.
