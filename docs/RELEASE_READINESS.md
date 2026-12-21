# Seekspan v0.1.0 release readiness

**Decision on 21 December 2026 — conditional go for internal preparation only. Hold public distribution and candidate sign-off.** The frozen MVP has working end-to-end evidence for its intended Windows and Android pair. There is enough evidence to prepare a candidate and finish the gates below. A physical 1 GiB send failed under overlapping load. The root cause remains open despite the successful repeat. Signing, packaging, hosted verification and notices also remain open. No release, production key, version bump, commit or push was made.

Reviewed `fix/mvp-hardening` starting from clean `a8ecb2e18a2b9bf35b7cdc5dcc6bc9bc006d41a4` with subsequent working-tree changes. Read the [finding register](SECURITY_AUDIT.md#findings-register), [Android grant-loss experiment](SECURITY_AUDIT.md#android-grant-loss) and [benchmark record](TESTING.md#hardening-audit). This assessment does not establish independent certification.

## Release gates

| Gate | State | Evidence and remaining work |
| --- | --- | --- |
| Critical findings | Clear in scope | None confirmed. Reopen on new evidence. |
| High findings | Clear in scope | None confirmed. A signing prerequisite remains a distribution gate. |
| Medium and low findings | Conditional | SS-01 through SS-06 have focused changes and local evidence. SS-09 remains open. External grant timing, cleanup after OS failure and heavy-load reliability have residual uncertainty. |
| Data loss | Conditional | Existing Windows target survived collision. Faults, interrupted transfers and integrity errors did not report a verified save. Android public creation is non-atomic. Complete real interruption and provider recovery checks. |
| Authorization | Pass for tested paths | No grants after pairing or re-pairing. Both ranking branches scoped. Active withdrawal, revocation and shutdown interrupted live transfers. No new offers after confirmed read loss. |
| Migration | Pass for synthetic histories | v1–v5 upgrade coverage, v6 rollback, foreign keys and newer-schema refusal. Missing Windows identity stays null until refresh. Verify a disposable real upgrade on the final package. |
| Native resources | Conditional | Reader leases, close paths, descriptor checks, guarded NTFS handles and test cleanup covered. Test force-stop during staging and publication, privileged symlink fixtures and prolonged provider stalls. |
| Reliability | **Hold sign-off** | Investigate SS-09 and establish a tested operating limit for concurrent load. Separate transport idle expiry, scheduling delay, provider activity and policy denial with timestamped, metadata-free diagnostics. Retest both directions under load. |
| Automated checks | Local pass | Locked and ordinary Pub resolution, Dart formatting including tool, analysis, 424 Flutter passes with two skips, 248 peer passes within that coverage and 36 physical Android instrumentation passes. No new package. |
| Physical acceptance | Partial | Camera pairing twice, both search directions, search-only, combined and offline UI, live changes, restart and all ten verified copies passed with assistance. Outstanding manual items below. |
| Performance | Conditional | Scanner, 100,000-file indexing, queued search, fresh TLS, revalidation costs and file sizes through 1 GiB measured. Large transfers have limited samples. Record more runs before setting expectations. |
| Dependencies | Partial | 122 version queries with no OSV match. Vendor components and license reconciliation remain. See [supply chain scope](SECURITY_AUDIT.md#supply-chain-and-packaging). |
| Hosted CI | **Pending** | Ubuntu 24.04 workflow reviewed. The current branch has no hosted result for these local edits. Run on a clean hosted runner when authorized. Native Windows and Android checks are separate. |
| Android signing | **Blocked for distribution** | APK v2 verifies under Android Debug. Choose a production signing and recovery process, validate upgrade paths and verify a signed candidate. No key creation was authorized or performed. |
| Windows packaging | **Blocked for distribution** | x64 release runner built, unsigned. Decide packaging, support/cache continuity, signing, installation, upgrade and uninstall behavior. Test on a clean supported host. |
| Documentation | Updated | Workflow, threats, checks and release limits documented. Keep adverse measurements with successful retries. |
| Privacy | Pending publication review | Explain private plaintext metadata, OS backup limits, discovery visibility, exported signing material during TLS, camera handling, opt-in query disclosure, granted enumeration, recipient retention, temporary copies and deletion limitations. Finalize public disclosures and notices. |
| Supported systems | Partial | Windows 11 build 26300 x64 on local NTFS and OnePlus Nord 4 Android 16 API 36 ARM64 were exercised. Minimum APK API 24. Android retrieval requires API 29 or later and system local storage. Test lower API levels, permission restrictions and other devices before extending claims. |

## Build identity and checks

Flutter 3.50.2 stable at 7ba05ddf9b, Dart 3.14.2, SQLite 3.54.1 in the host benchmark, schema 6. Both Windows and Android are still the 1.0.0+1 scaffold. v0.1.0 remains the intended product release.

| Local output | Inspection |
| --- | --- |
| Windows x64 release | `build/windows/x64/runner/Release/seekspan.exe`, version 1.0.0+1. Keep the DLLs, native assets and data with the runner. |
| Standard Flutter release APK | `build/app/outputs/flutter-apk/app-release.apk`, 21,826,742 bytes. Flutter, SQLite and app code are ARM64. Other plugin JNI files advertise armeabi-v7a and x86_64 too. Do not infer those platforms work. |
| ARM64-only release APK | `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`, 22,134,321 bytes. SHA-256 `E5CC35E4C71F3F19648E70DE12DDD2A6696A6E86A1BBCEAB4F49B633533A12E4`. Only arm64-v8a. Flutter, app, dartjni, SQLite and two camera JNI libraries. |

Ran `flutter build windows --release --no-pub` and `flutter build apk --release --target-platform android-arm64 --no-pub`, then the existing [version-preserving Gradle split procedure](TESTING.md#local-recovery-validation-december-12-2026). Verified package com.seekspan.seekspan, version 1.0.0 code 1, min 24, compile/target 36, MainActivity, one Android Debug signer and v2 signature. Manifest inspection found Internet, multicast, optional camera use and the app-specific receiver permission. No broad storage access. Both compiled XML resources were resolved by ID and all six exclusions verified under legacy backup, cloud and device transfer. No ordinary installed app was upgraded. The physical walkthrough used disposable instrumented builds, distinct from these normal artifacts.

## Manual acceptance

A tick means the stated scope was exercised. It does not indicate every possible platform condition was covered.

- [x] Fresh isolated apps opened offline. Synthetic folders contained 29 files on each device. Cold start preserved local indexes and pairing and required networking to be enabled again.
- [x] Operator scanned Windows QR with the OnePlus camera. Both apps reported pairing. Checked no initial sharing, explicit folder grants, search only and authorized pagination of 20 then 4 results. A separate unshared root and SQL exclusion are covered by automation.
- [x] Both directions of live search worked. The operator reported combined local and phone matches on Windows and retained Windows results with the phone offline or unreachable after editing the query.
- [x] Verified independent source and destination SHA-256 for empty Unicode, 1 MiB, 10 MiB, 100 MiB and 1 GiB in each direction. Android selected a synthetic destination through the real picker. The Windows driver supplied the save folder. Tested Windows collision, receiver cancellation, grant loss, active withdrawal, source networking shutdown and active peer revocation.
- [x] After revocation each test trust list was empty. Following the operator's second QR pairing, both showed one peer and zero grants. Both denied metadata queries until explicitly regranted. Test networking was turned off before shutdown.
- [ ] On an uninstrumented candidate, have the operator drive both native pickers, initial onboarding, local-only filtering, a failed and recovered refresh, a migrated Windows folder and duplicate folder labels. Check consent against the intended folder ID and timestamp. Verify search-only denial using the product UI on both sides.
- [ ] Exercise manual full-fingerprint pairing, camera denial and recovery, stale invitations, address reassignment, hotspot change, disabled multicast and an actual network drop. Repeat an offline partial query in the Android UI. Do not alter security controls to obtain a pass.
- [ ] Measure Settings-driven grant removal where supported, check recovery after provider refusal and force-stop at save boundaries, and verify backup and device-transfer exclusions on actual restore. Inspect any partial public output manually before retrying.
- [ ] Run light/dark themes, smallest supported viewport, large fonts, keyboard traversal and screen readers on final hardware. Automated widget evidence includes keyboard approval dismissal, scaling, desktop/mobile sizing and transfer phases. A complete accessibility walkthrough is outstanding.
- [ ] Repeat a load matrix on isolated devices with and without builds, concurrent search and indexing, backpressure and delayed storage. Preserve failures, verify hashes and account for every artifact. A local index operation intentionally invalidates serving authority. Do not weaken checks to meet performance targets.

## Handoff and residual limits

The supported evaluation boundary is an explicit private IPv4 LAN, foreground apps, owner-selected local NTFS and the supported system SAF provider. Pairing, discovery and endpoint selection convey no file rights. Metadata is historical, search can enumerate a permitted index, and recipients can retain results and files. Trust in the local account, OS and provider is fundamental. Sampling a persisted read trades a bounded admission window for fewer provider operations. This limitation is acceptable for isolated evaluation while the UI and operator can stop sharing directly. It is not a zero-byte external revocation promise.

The work touches CI and Gradle integrity checks, the Android transfer worker and native test, TLS file admission, grant revalidation, Windows handle cleanup, transfer coordination and UI, Index and folder consent, six Dart test files, the root guides, architecture, MVP, protocol, roadmap, testing, threat model and ADR 0012. The two new documents are this review and SECURITY_AUDIT.md. No architecture replacement was required.

The isolated Android applications and generated phone files were removed. The original package and an unrelated pre-existing fixture remained installed. The isolated Windows application was closed. Automatic approval review blocked its cleanup. The private handoff lists Windows fixture and log paths. They include disposable credentials and must stay out of distribution.
