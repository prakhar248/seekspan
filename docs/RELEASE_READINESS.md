# Seekspan v0.1.0 release readiness

**21 December 2026 — proceed with internal preparation only. Hold candidate sign-off and public distribution.** The follow-up on fix/release-readiness started at clean 3d46d3786ba3ef7dadf952298c76ac3d6c769b8b, merge #16. The [finding register](SECURITY_AUDIT.md#findings-register) separates the corrected search race from the still unexplained physical interruption. See the [new trials](TESTING.md#release-closure) and the [prior external permission experiment](SECURITY_AUDIT.md#android-grant-loss).

## Image text gate

The OCR extension introduces schema 7, native code, trained data, an opt-in content permission and a versioned search profile. Require the [OCR acceptance run](TESTING.md#image-text) in both directions. Check source pins, license texts, the model digest, release identities, migration and low-resource behavior. Keep the earlier signing, platform, supply chain and transfer gates open.

## Milestone 15.2

The clean starting revision was merge #17 at 4764ae1 on the new local branch chore/release-preparation. The [internal package guide](INTERNAL_RELEASE.md) covers the proposed version map, branding, prerequisites, validation and distribution choices. [Current checks](TESTING.md#internal-release-preparation) passed locally with 433 Flutter tests, two skips and 36 Android instrumentation tests. There is an unsigned Windows ZIP and a development-signed ARM64 APK for isolated evaluation. Neither is a candidate for public distribution. All outstanding gates below remain open.

## Previous reliability milestone

On Flutter 3.50.2 and Dart 3.14.2, locked resolution, formatting and analysis passed. The Windows suite passed 431 with two skips, including 253 peer passes. The isolated Android instrumentation suite passed 36. Both normal release configurations built at 1.0.0+1. See [local checks and artifact hashes](TESTING.md#local-checks-and-artifacts).

The [physical measurements](TESTING.md#physical-measurements) include every recorded trial. All 18 completed copies matched independent hashes. The pair reconnected across an address change with discovery stopped on Windows. During the [reverse transfers](TESTING.md#storage-network-and-lifecycle) the Android provider preserved both copies in the same synthetic folder. The separate intended output folder remained empty. Verify folder choice and the resulting location during operator acceptance.

## Release gates

| Gate | Classification | Evidence or next action |
| --- | --- | --- |
| SS-01–07 | Resolved with regression evidence | Scoped fixes only. No critical or high product finding confirmed in the earlier review. New ordered contention, timeout, withdrawal, lifecycle and migration tests supplement earlier evidence. |
| SS-09 reliability | Open release blocker | Search overlap failed in three of four 100 MiB trials before the fix and zero of four after. The original 288 MiB interruption lacks cause evidence. Obtain an idle baseline and repeat sustained mixed load in both directions with sender and receiver timing before setting support limits. |
| External Android grant loss | Accepted documented operating limitation | 256 KiB or 250 ms admission budget. External detection is sampled. Prior buffered bytes cannot be withdrawn. Settings-driven removal remains unverified. |
| Storage | Accepted documented operating limitation | Supported NTFS and system SAF only. Windows rename does not replace. Android public copy is non-atomic. Never promise automatic cleanup of ambiguous public output. |
| Interruption and upgrade | Unverified | Injected capacity and publication failures, native missing provider and synthetic v5 migration are covered. Forced Windows exit during staging left no file. Check provider crash during public save, interrupted rename, live backup restore and installed upgrade on actual candidates. |
| Network and UI | Unverified | See [measurements](TESTING.md#release-closure) and the operator checklist below. Driver activity cannot sign off an uninstrumented UI. |
| Notices and privacy | Open release blocker | [Inventory](../THIRD_PARTY_NOTICES.md) and [supplement](../THIRD_PARTY_LICENSES.txt) prepared. Confirm font and embedded terms, recipient access to notices and disclosures on final artifacts. |
| Current hosted build | Unverified | The historical job below covers merge #16. A successful fresh job for the final revision is still required. |
| SS-08 signing and packaging | Open release blocker | Android release still uses Android Debug. Windows ZIP is unsigned. Decisions, installation testing and production provenance are outstanding. |
| Platform range | Unverified | Windows 11 x64 local NTFS and OnePlus Nord 4 Android 16 ARM64 are the evaluation pair. Test older supported devices and restrictions before broadening claims. |

## Hosted CI

Inspected [run 50776951800](https://github.com/prakhar248/seekspan/actions/runs/50776951800) for the main push at 3d46d37 and [job 156693374304](https://github.com/prakhar248/seekspan/actions/runs/50776951800/job/156693374304). Ubuntu 24.04 passed locked resolution, formatting (111 files), analysis and 375 tests with 51 skips. Cache hits included Flutter stable 3.50.2 at 7ba05ddf9b and Pub. This is evidence for the merge, with different platform skips. It does not prove a cold download or validate these local changes.

The workflow grants contents read, disables persisted checkout credentials and pins checkout and flutter-action by full SHA. It enforces the Pub lock, uses --no-pub for analysis and tests, and now formats lib, test and tool. The default test discovery includes test/peer. Physical and benchmark tools remain opt-in. A clean runner needs network access to fetch the pinned SDK, Pub archives and SQLite hook asset, plus working native build tools. The locked hook checks the selected native digest. Action internals, OS image drift, cold bootstrap and full Gradle dependency verification remain separate concerns. No Android or Windows build runs on this Ubuntu job.

After approving the diff and authorizing a commit and push, publish chore/release-preparation to the origin, then open a PR targeting main or choose **Actions → CI → Run workflow → chore/release-preparation → Run workflow**. A branch push alone does not match the push filter. Check the exact head SHA, job steps, native asset resolution, results and skips. Archive the run URL and inspect failures before signing off. No remote write or trigger was performed here.

## Internal release preparation

Owner decisions are required before changing version, choosing distribution channels, selecting a project license or adopting signing identities.

1. Approve the v0.1.0 mapping from the existing 1.0.0+1 scaffold, monotonically increasing Android code and Windows package/file versions. Check any existing install paths and downgrade rules. Do not assume a debug install can upgrade to a differently signed package.
2. Approve Android key custody, offline backup, recovery, rotation and upload versus app-signing responsibilities. Gate release tasks on a protected signing configuration with no debug fallback. Keep secrets out of source, artifacts and logs. After approval, build both the selected APK splits and AAB from lib/main.dart and the same lock. Inspect bundle-generated APKs, verify certificate fingerprints, ABI, mapping files, manifest, target 36, min 24, optional camera, no broad storage grant and all backup rules. Exercise API 24–28 search-only and API 29+ supported local-provider retrieval separately. See [Android signing guidance](https://developer.android.com/studio/publish/app-signing).
3. Approve Windows installer or MSIX, publisher identity, timestamping and support baseline. Include the entire x64 runner, data, DLLs, native assets, notices and approved runtime prerequisites. Verify identity storage, DPAPI scope, app support/cache locations, firewall behavior, repair, upgrade, uninstall and retained user data. See [Flutter Windows deployment](https://docs.flutter.dev/deployment/windows).
4. Review plaintext index and trust storage, OS backup limits, transient key access, camera use, LAN presence and query disclosure, recipient retention, grant timing, staging residue and deletion limits. Approve final disclosures and notices. No channel or project license has been chosen.
5. Build from reviewed, pinned inputs on clean isolated workers. Restrict signing access, record tool versions and source revision, and remove synthetic hooks. Check signatures first, then record SHA-256, size and version for every final artifact. Keep symbols and private logs separate. Test clean install, same-signer upgrade, mismatched signer refusal, rollback safety and v5 migration on disposable data. Verify trust, grants and metadata. Refresh old Windows folders to enable retrieval. Do not reset databases or reuse test keys.

## Historical build identity and checks

These sizes and hashes refer only to the earlier hardening review. Use the [current validation record](TESTING.md#release-closure) for this branch.

Flutter 3.50.2 stable at 7ba05ddf9b, Dart 3.14.2, SQLite 3.54.1 in the host benchmark, schema 6. Both Windows and Android are still the 1.0.0+1 scaffold. v0.1.0 remains the intended product release.

| Local output | Inspection |
| --- | --- |
| Windows x64 release | `build/windows/x64/runner/Release/seekspan.exe`, version 1.0.0+1. Keep the DLLs, native assets and data with the runner. |
| Standard Flutter release APK | `build/app/outputs/flutter-apk/app-release.apk`, 21,826,742 bytes. Flutter, SQLite and app code are ARM64. Other plugin JNI files advertise armeabi-v7a and x86_64 too. Do not infer those platforms work. |
| ARM64-only release APK | `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`, 22,134,321 bytes. SHA-256 `E5CC35E4C71F3F19648E70DE12DDD2A6696A6E86A1BBCEAB4F49B633533A12E4`. Only arm64-v8a. Flutter, app, dartjni, SQLite and two camera JNI libraries. |

Ran `flutter build windows --release --no-pub` and `flutter build apk --release --target-platform android-arm64 --no-pub`, then the existing [version-preserving Gradle split procedure](TESTING.md#local-recovery-validation-december-12-2026). Verified package com.seekspan.seekspan, version 1.0.0 code 1, min 24, compile/target 36, MainActivity, one Android Debug signer and v2 signature. Manifest inspection found Internet, multicast, optional camera use and the app-specific receiver permission. No broad storage access. Both compiled XML resources were resolved by ID and all six exclusions verified under legacy backup, cloud and device transfer. No ordinary installed app was upgraded. The physical walkthrough used disposable instrumented builds, distinct from these normal artifacts.

## Manual acceptance

Run on clean, uninstrumented candidates with synthetic data. Record build hash, OS, operator, date, expected versus observed result and any residue for each item. All boxes refer to final human acceptance and remain open. See [current assisted results](TESTING.md#storage-network-and-lifecycle) and [earlier measurements](TESTING.md#physical-release-mode-measurements).

- [ ] Fresh install both apps. Verify offline onboarding, networking off, empty trust and clear consent. Cancel each folder picker once. Index separate nested folders with duplicate labels and an unselected neighbor. Filter locally, fail and recover a refresh and check migrated Windows guidance.
- [ ] Scan a Windows QR with the actual Android camera under light and dark themes. Deny camera permission, recover and use manual full-fingerprint fallback. Reject expired and superseded invitations. Cancel from each device in turn. Compare full identities, approve and confirm.
- [ ] Verify private defaults, folder identity and timestamp clarity. Grant search only, confirm no download, then grant retrieval separately. Check duplicate filenames, combined results, remote pagination and partial results with one peer offline.
- [ ] Download each way through real destination pickers. Check the displayed folder and actual saved location against a distinct intended destination. Cancel at selection and mid-transfer from each side. Verify hashes, non-replacement, provider refusal, incomplete-file warnings, storage recovery and retry from zero.
- [ ] Withdraw sharing and revoke the peer during active work. Exercise Settings-driven external permission removal separately. Restart both apps. Check retained index, expected trust and permissions, networking off, durable revocation and empty grants on fresh pairing.
- [ ] Change addresses and controlled hotspots, block discovery through the test setup, try manual entry and reconnect a trusted device. Confirm a changed identity fails. Drop the link during a transfer and inspect both sides before retry.
- [ ] Try large text, light/dark contrast, small phone, rotation and resizable mobile views where available. Resize Windows, traverse by keyboard, dismiss dialogs, check focus, announcements and screen reader output.

## Handoff and residual limits

The supported evaluation boundary is an explicit private IPv4 LAN, foreground apps, owner-selected local NTFS and the supported system SAF provider. Pairing, discovery and endpoint selection convey no file rights. Metadata is historical, search can enumerate a permitted index, and recipients can retain results and files. Trust in the local account, OS and provider is fundamental. Sampling a persisted read trades a bounded admission window for fewer provider operations. This limitation is acceptable for isolated evaluation while the UI and operator can stop sharing directly. It is not a zero-byte external revocation promise.

The closure Android app, instrumentation packages and synthetic phone files were removed. The disposable Windows runner and capture stopped. Automatic approval review blocked Windows cleanup. The sibling scratch checkout `ssclose3d46`, its two `com.seekspan.closure3d46` support and cache roots, and the ignored `.dart_tool/closure` directory remain local. Two Flutter plugin junctions in the scratch checkout point into the shared Pub cache. Preserve the targets. Keep test identities, fixtures and diagnostics out of distribution. The earlier hardening artifacts were left alone.
