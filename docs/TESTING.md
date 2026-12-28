# Testing and benchmarks

## Image text

Use synthetic data and separate installation identities. Keep existing installations and grants untouched. The fixture set in test/fixtures/ocr contains generated images of a fictional exam schedule in five encodings, one blank page and one rotated JPEG with EXIF orientation. No user files or photographs.

### Automated OCR checks

Run from the repository root with the [native prerequisites](ARCHITECTURE.md#building-the-ocr-library). On Windows use the following commands sequentially. The Flutter test process can keep the SQLite DLL open while another invocation tries to rebuild it.

```powershell
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze --no-pub
flutter build windows --release --no-pub
flutter test --no-pub -j 2 --dart-define=OCR_LIBRARY=build/windows/x64/runner/Release/seekspan_ocr.dll
flutter test --no-pub -r expanded tool/benchmark_ocr_test.dart
flutter build apk --release --target-platform android-arm64 --no-pub
```

The ordinary suite uses an injected engine for controller checks and real SQLite. It exercises v6 upgrade rollback and preservation, recovery, bounds, cancellation, retries, empty and permanent failures, ranking, keysets, filters, duplicates, snippets, consent, TLS and protocol validation. test/ocr/native_test.dart requires OCR_LIBRARY. Without that argument it reports a skip. Repeat with the Debug DLL. Neither host suite exercises a real phone picker. Use [internal packaging](INTERNAL_RELEASE.md) to check the final version-preserving ARM64 split, permissions, signature, backup rules, DLL, SO, model digest and notices.

For Android use the [isolated Gradle override](#android-saf-validation) with a new unused application ID. Set -Ptarget=tool/ocr_smoke.dart and -Ptarget-platform=android-arm64 for a smoke build. The fixture renders synthetic text in memory, exercises Dart FFI with packaged assets and a private disposable v7 database, and reports only a fixed status, timing and RSS. Check the APK identity with aapt before installation. Start the package's com.seekspan.seekspan.MainActivity and filter logcat to that PID and SeekspanOcr. A PASS requires recognition and an image-text search hit. For a network-denied release test use an isolated release manifest overlay that removes android.permission.INTERNET with tools:node="remove". Confirm absence in the compiled manifest before installing. Keep this overlay outside production. Run :app:assembleDebug and :app:assembleDebugAndroidTest separately with -Ptarget=lib/main.dart, verify both IDs and the instrumentation target, then run AndroidJUnitRunner against the disposable package. Remove both packages afterwards.

### Benchmark protocol

The Windows harness imports four copies of the 930 × 230 schedule in each of five encodings, an EXIF-rotated JPEG and a blank PNG. It uses the system Arial font to render eight additional timetable screenshots and pages in memory before timing. Sparse and dense layouts each run at 1080 × 1920, 1920 × 1080, 1600 × 2200 and 3000 × 4000. The font stays on the host. One fresh engine is reused for all 30 images. The stopwatch for each recognition includes decode, preprocessing, isolate traffic and native processing. Throughput includes claims, guarded reads and commits after metadata scan. Poll process RSS every 20 ms while processing. Report nearest-rank p50 and p95 over 30 recognition calls and 50 warm local searches. Repeat a complete scan, assert zero queued work, change one file and delete another. Measure uncompressed runner directory bytes and the same Flutter ARM64 APK command on each revision. Keep the Gradle split measurement separate. These synthetic workloads measure wiring, overhead and the effect of larger rasters. They cannot characterize camera photos or sustained battery, temperature, accuracy and memory behavior.

### Local validation on 26 December 2026

The OCR branch started at 002716c. Flutter 3.50.2 and Dart 3.14.2 used the locked packages. The Windows tests loaded the built native library from an absolute path. No Tesseract executable was on PATH. A separate Windows process loaded the DLL in a fresh temporary directory with an empty PATH and no TESSDATA_PREFIX, initialized it with the model from the ZIP and recognized the synthetic BMP. Dependency inspection found only Windows system and Visual C++ runtime imports for the DLL. The ARM64 shared library imports libc, libdl and libm. Both release formats include the same 4,113,088-byte English asset with the pinned digest.

**Windows host.** Locked resolution, repository formatting and Flutter analysis passed. The suite using the release DLL passed 452 tests with two skips. One check runs on non-Windows hosts and Windows denied symlink creation for another fixture. Ten focused tests passed with the debug DLL. After adding a separate pause and confirmed deletion widget test, all 11 focused tests passed with the release DLL. These runs overlap with the full suite. Three Python packaging tests passed. The host exercised a real NTFS scan and real Tesseract, plus authenticated loopback search, grant changes and original download regression tests. The peer authorization tests seed synthetic text independently of recognition. They do not establish physical interoperability.

**One Windows benchmark run.** Flutter test host with release DLL, synthetic files only. All 29 text images matched the expected phrase and the blank page produced no text. The unchanged refresh queued no jobs. After modifying one image and deleting another, 27 hits remained and only the changed image was queued. Results are observations on this machine, with no claim about recognition accuracy on arbitrary images.

| Measurement | Observed |
| --- | ---: |
| Initialization including model load | 592 ms |
| Claim, read, recognize and commit 30 files after scan | 15.772 s, 1.90 images/s |
| Decode and recognize p50 / p95 | 202.59 / 1,658.77 ms |
| Process RSS before initialization / sampled peak | 142.36 / 279.80 MiB |
| First page of local search p50 / p95 | 7.76 / 9.53 ms |
| Full unchanged scan and publication | 60.96 ms |

RSS includes the test runtime, fixture generation caches and native libraries. Sampling can miss peaks. It does not measure a per-image limit.

| Artifact measured with the same command | Baseline bytes | OCR bytes | Change in bytes |
| --- | ---: | ---: | ---: |
| Windows x64 release runner directory including build manifest | 32,888,553 | 39,047,228 | +6,158,675 |
| Flutter release APK targeting ARM64 before splitting | 22,628,136 | 27,525,476 | +4,897,340 |

These deltas cover the entire feature. The release DLL is 1,931,776 bytes. The ARM64 SO is 2,991,856 bytes before APK compression. The internal Windows ZIP is 16,828,526 bytes. The separately staged, version-preserving ARM64 APK is 27,980,071 bytes. The package verifier checked the file allowlists, application identities, signature policy, notices, model digest and Android backup exclusions. Both staged SHA-256 checksums were independently recomputed. The intermediate Flutter APK is for size comparison only.

**Physical Android 16, OnePlus CPH2661, ARM64.** Separate, freshly installed synthetic packages recognized the rendered PNG and found it in a real SQLite image-text query. Debug observed 697 ms initialization and 216 ms recognition. Release with INTERNET absent from the compiled manifest observed 423 ms initialization and 33 ms recognition, with a process RSS sample of 221,425,664 bytes after cleanup. These single observations do not measure typical phone performance. Radio settings were unchanged. An initial instrumentation run against the headless smoke target timed out on a camera activity test. With the normal application entry point under the disposable ID, all 36 instrumentation tests passed. The test packages were removed. This evidence covers the engine, synthetic database path and existing native tests. It does not exercise an end-to-end SAF image import or real camera pairing.

### Physical acceptance still required

1. On clean disposable accounts install the normal artifacts. Disconnect internet access. Use My folders to choose only a generated NTFS directory and a local Android SAF tree with test/fixtures/ocr. Keep a neighboring folder private. Confirm names work before recognition.
2. On each device enable image reading only for the intended folder. Hide, resume, pause, restart and check counts and **Operating Systems** results. Check snippets, keyboard focus, screen readers, large text and both themes. Refresh after modifying and deleting images. Revoke the actual persisted read, resume and check that image text is purged while historical filenames follow existing policy.
3. On an isolated LAN pair in both roles, verify both fingerprints and keep apps visible. Confirm no snippet with only search permission, then enable image text on one root. Request an original only after separately granting downloads. Verify its digest. Revoke while a query is pending and test a stale cursor, a new pairing and an overlapping private tree. Check both directions.
4. Test resource pressure on disposable storage, a provider that becomes unavailable, compressed TIFF and HEIF exclusions, low contrast, larger photos, thermal throttling and interruption during recognition. Confirm pause retains earlier results and removal eliminates them without touching the image.

## Internal release preparation

Milestone 15.2, 21–22 December 2026. The checkout was clean at 62c561111a88e794c52a315c34d697151816cd96 on fix/release-readiness. The expected preparation branch was absent. Fetched main and verified merge #17 at 4764ae1c2be184398a9513f3c0048987de003b9b had the same tree before creating chore/release-preparation locally. Results refer to the uncommitted changes on that base. No candidate tags, hosted run or publication. See the [package guide](INTERNAL_RELEASE.md).

| Local check | Result |
| --- | --- |
| Flutter 3.50.2, Dart 3.14.2 | Locked Pub resolution, repository-wide format verification (119 files) and flutter analyze passed. Lock unchanged. |
| UI | 37 focused tests passed after fixing a merged progress label and extra Settings scroll region. The initial failed assertion left a suspended test worker that was stopped. Offline document contents, version consistency, F3 route isolation, picker guidance, cancellation and progress are covered. |
| Full Windows suite | flutter test -j 2 -r expanded passed 433 with two skips. The alternate platform adapter and a privilege-dependent symlink case did not run. |
| Android instrumentation | 36 passed on the attached OnePlus in isolated debug and test packages. Verified both IDs and instrumentation target before install. Removed both packages afterward. Installed Seekspan stayed in place. The native run preceded the last Dart layout refinements. |
| Windows | flutter build windows --release --no-pub passed. Unsigned 1.0.0+1 runner. The display title changed while storage names were preserved. |
| Android | ARM64 Gradle split with the [documented flags](../tool/build_internal.ps1) passed. An initial extra Gradle inventory task failed on ambiguous JNI artifact variants. Repeated with the resolved component graph and verified the APK with aapt, aapt2 and apksigner. |
| Packaging | Three Python negative tests passed. The first packaging check rejected the earlier Windows output before the build finished. Two later runs over the completed builds produced identical SHA-256 values. The PowerShell wrapper was syntax-checked. The individual build and packaging steps ran locally. A clean, end-to-end wrapper run is pending. |

### Internal artifact inventory

Outputs in the ignored build/internal152 directory include SHA256SUMS.txt. Hashes identify this local build only.

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| Seekspan-1.0.0+1-internal-windows-x64.zip | 13,679,190 | bb987c783c080a39310b965c2a28e5f68501d6ae25b987896e1294bfddb43f68 |
| Seekspan-1.0.0+1-internal-android-arm64.apk | 22,611,799 | fbe0c6405c1d2232c36dbba44d6b7c8776dc9b49108d11baccafe1ced4faf2dd |

- APK com.seekspan.seekspan, Seekspan, MainActivity, 1.0.0 code 1, min 24, compile/target 36. Only arm64-v8a. One Android Debug v2 signer with certificate SHA-256 43bc9615e96f53c279b6c9b5a7e7c4a5f8097af1511e1835b4452858e2adca8c. The packager checked all four permissions, optional camera, six native libraries and six exclusions in each of three backup sections.
- Compared 23 ZIP entries and 360 APK entries with the packaging rules. No unexpected runtime assets, test packages, database files, exposed key markers or Windows native asset build paths were found in the checks. The Kotlin DebugProbesKt.bin resource matched kotlinx-coroutines-core-jvm 1.8.1. These checks do not guarantee arbitrary binaries are clean.
- Complete Flutter notices decompressed to the same 1,387,984 bytes. Matched all 62 hosted license texts after whitespace normalization and 60 external Android modules by coordinate and version. The remaining graph nodes were the app and two local JNI projects. SQLite binaries identified 3.54.1. Both CameraX ARM64 JNI files matched camera-core 1.5.3. Checked packaged privacy and notice files byte for byte. See the [inventory](../THIRD_PARTY_NOTICES.md) for unresolved font, embedded and distribution terms.
- Extracted the ZIP to a separate directory with spaces. The ordinary runner would open existing operator storage. Linked the same production object files with distinct CompanyName and ProductName resources for an isolated startup alongside the unchanged packaged data. Started from a different working directory with a system-only PATH. Confirmed the Seekspan window title, loaded Flutter and SQLite from the extracted folder and MSVC from System32. Neither JVM nor dartjni loaded at startup. The isolated process exited after a window close request. Its new database passed integrity check at schema 6 with zero files and peers. The test launcher is outside the ZIP. This validates the packaged runtime under isolation. Repeat with the exact archived EXE in a fresh account before sign-off.
- No new manual UI sign-off, real installed upgrade, Settings permission recovery, backup restore, sustained reliability closure or production signing. [Open gates](RELEASE_READINESS.md) remain in force.

## Release closure

21 December 2026, clean start 3d46d3786ba3ef7dadf952298c76ac3d6c769b8b on fix/release-readiness. See [decision and operator checks](RELEASE_READINESS.md) and [failure analysis](SECURITY_AUDIT.md#release-closure-on-21-december-2026). The hardening audit and all earlier measurements below are historical. The original 288 MiB event has no sufficiently detailed trace to attribute it to the race found here.

### Reproduction

1. Use Windows x64 on NTFS, 12 logical CPUs and approximately 16 GiB of RAM, and a OnePlus Nord 4 running Android 16 ARM64. Use only an isolated release-mode copy on each device. Verify a fresh Android application ID and unique Windows CompanyName/ProductName in the executable and both resolved storage paths before launching. Leave ordinary apps and firewall settings untouched. Preserve Flutter-generated plugin registrants when preparing a clean copy.
2. Create two files of zeros on the phone with 100 and 1,024 MiB, and a separate Windows input containing 800 small text files and a 100 MiB file beginning with byte 42 followed by zeros. Use separate empty output folders. Hash sources independently using sha256sum or Get-FileHash. Use the normal Android tree picker, controlled /24, camera QR and approvals. The test driver checks the exact synthetic selection, configures only that folder for the single test peer and supplies the Windows output directory. Disable discovery on the requesting test controller and ping a manually entered private endpoint with the existing pin.
3. On each trial call requestPage to obtain a new retrieval offer, then TransferCoordinator.download. Use the production storage adapters, 64 KiB chunks, application-scoped database, TLS and both watchdogs. Retain only synthetic measurements. Compare the saved hash independently with the original and move each verified fixture to a distinct empty name between trials. Check for residue on failures. The drivers and transient command inputs are outside the distributed tree.
4. For CPU overlap hash 1 MiB buffers on three worker threads. For disk overlap cycle a 64 MiB scratch file, syncing 1 MiB writes with 25 ms pauses, at most 4,096 writes. Stop at transfer end. For indexing refresh the Windows **receiver** index. For search run a local Windows query and a fresh authorized Android request together. Pause 600 ms between iterations. Counts are completed calls, without asserting the contents of each concurrent reply. A refresh on the **sender** invalidates service by design and is tested separately.
5. Reproduce the check race independently with `flutter test --no-pub test/peer/sharing_test.dart --plain-name back-to-back`. Hold the first search probe, start revalidation on a granted transfer, then immediately revalidate the search as the real scoped query does. Block this second probe, alternatively withdraw the grant or hold past the budget, and count independent probes. Before correction the unchanged case failed with false, while the negative controls passed. After correction all three passed. The single 250 ms wait budget does not reset. A stale generation still denies. No failed native probe is retried.
6. Retain failed attempts as well as repeats. For a development run overlap a Gradle ARM64 release build and two-worker Flutter tests, followed by the dedicated peer subset and Windows release build. Observe host memory and avoid stacking additional build jobs. Scheduling and driver overhead, background work, cache warmth and Wi-Fi vary. The baseline has no added stress worker. Mean system CPU remained at 71% and 77% during those two trials. A genuinely idle host baseline is still missing. These are observations on a single pair, without an SLA.

### Physical measurements

Android to Windows. Rows 1–13 precede the contention correction. Rows 14 onward use the corrected Android sender and the same Windows receiver code. The Android fixture was updated under its own ID only. Both apps restarted with one folder and one peer, networking off. Manual ping succeeded again after re-enablement. The operator used the camera, pairing screens and phone picker. Driver-assisted downloads are separate from uninstrumented acceptance.

Receiver seconds and MiB/s use session creation through publication or interruption, excluding subsequent independent hashing. Failed rates describe partial progress only. Gap is the maximum interval between consecutive completed payload writes, excluding first and terminal waits. Lag is the maximum observed excess over a 100 ms periodic timer interval. I/O is the maximum duration across stage, write and digest calls, including scheduling and hashing. All three are milliseconds. Host CPU is the mean of system samples. RSS is maximum sampled receiver working set and free is minimum sampled host available memory, both MiB. Sampling approximately every 500 ms can miss extremes. The two devices’ wall clocks were not synchronized for latency subtraction.

| # | Work | Bytes | Result | Seconds | MiB/s | Gap | Lag | I/O | CPU % | RSS | Free |
| ---: | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | Baseline | 104857600 | Hash OK | 20.568 | 4.86 | 64 | 14 | 19 | 71 | 258 | 2895 |
| 2 | Baseline | 104857600 | Hash OK | 21.380 | 4.68 | 121 | 8 | 8 | 77 | 259 | 2918 |
| 3 | CPU | 104857600 | Hash OK | 21.657 | 4.62 | 109 | 34 | 101 | 91 | 258 | 2916 |
| 4 | CPU | 104857600 | Hash OK | 20.738 | 4.82 | 64 | 120 | 40 | 89 | 251 | 2925 |
| 5 | Disk | 104857600 | Hash OK | 21.267 | 4.70 | 65 | 17 | 19 | 72 | 252 | 2824 |
| 6 | Disk | 104857600 | Hash OK | 22.946 | 4.36 | 80 | 12 | 23 | 70 | 253 | 2884 |
| 7 | Index × 29 | 104857600 | Hash OK | 23.280 | 4.30 | 66 | 14 | 46 | 71 | 256 | 2886 |
| 8 | Index × 29 | 104857600 | Hash OK | 23.108 | 4.33 | 112 | 11 | 35 | 70 | 257 | 2978 |
| 9 | Search × 21 | 80674816 | Check / framing | 16.503 | 4.66 | 135 | 13 | 102 | 66 | 257 | 3001 |
| 10 | Search × 14 | 61341696 | Check / framing | 11.383 | 5.14 | 87 | 8 | 35 | 69 | 257 | 2937 |
| 11 | Search × 20 | 104857600 | Hash OK | 16.764 | 5.97 | 88 | 26 | 52 | 79 | 256 | 2974 |
| 12 | Search × 4 | 14680064 | Check / framing | 3.287 | 4.26 | 47 | 7 | 33 | 84 | 104 | 3907 |
| 13 | Mixed | 413270016 | Shutdown | 86.848 | 4.54 | 4068 | 15 | 78 | 72 | 110 | 3897 |
| 14 | Search × 30 | 104857600 | Hash OK | 25.909 | 3.86 | 364 | 35 | 200 | 95 | 214 | 6011 |
| 15 | Search × 36 | 104857600 | Hash OK | 33.041 | 3.03 | 1286 | 755 | 1249 | 99 | 214 | 5731 |
| 16 | Search × 35 | 104857600 | Hash OK | 29.677 | 3.37 | 157 | 18 | 94 | 99 | 214 | 6019 |
| 17 | Search × 29 | 104857600 | Hash OK | 24.030 | 4.16 | 216 | 21 | 202 | 96 | 215 | 6029 |
| 18 | Late tests | 1073741824 | Hash OK | 180.573 | 5.67 | 922 | 30 | 101 | 86 | 215 | 5393 |
| 19 | Build + test | 1073741824 | Hash OK | 194.132 | 5.27 | 519 | 14 | 42 | 97 | 216 | 3858 |
| 20 | Wi-Fi off | 397213696 | timeout | 89.675 | 4.22 | 175 | 18 | 49 | 81 | 216 | 4748 |
| 21 | Hotspot | 104857600 | Hash OK | 20.124 | 4.97 | 182 | 15 | 27 | 69 | 100 | 6614 |

- Rows 1–8 completed twice under each condition. Row 13 was a 1 GiB trial with a short test overlap. A Windows hide event preceded shutdown by 1 ms at 413,270,016 bytes. Android recorded disconnection at 413,728,768. The receiver directory was empty. Earlier in that trial a 4,068 ms gap recovered. No inference about the original stop follows.
- Rows 9–12 completed 1/4. For the three interruptions Android reported authorization check failure after 16.232, 10.147 and 3.121 seconds. Its maximum inter-chunk gaps were 71, 57 and 47 ms. Windows rejected truncated frames without publication. No idle timeout or explicit local withdrawal was observed. Post-fix rows 14–17 completed 4/4. A disposable counter observed five two-check waits of 19, 54, 43, 49 and 41 ms, plus four single-check waits. The largest observed Android send operation in these repeats took 4,461 ms. The Windows analyzer overlapped part of the repeats. A successful hash does not imply identical network conditions.
- Row 18 included the start of host tests late in the run. It took 180.529 s to verification and 180.573 s through publication. Row 19 overlapped the Android release build, host suite and peer subset. The Windows build started at the end of the run. Verification at 194.074 s and publication at 194.132 s followed a maximum 951 ms sender gap. The measured 97% CPU includes all other host processes. The largest sender-side source, permission and full revalidation calls were 131, 19 and 47 ms. This single sustained overlap cannot establish a reliable failure rate. Keep future repetitions in both directions separate from these data.

Across these 21 trials, 16 Windows copies passed independent SHA-256 verification. The five stops were three pre-fix check failures, one local shutdown and one deliberate Wi-Fi interruption. The forced exit below was a separate attempt. Both completed reverse transfers also matched.

| Synthetic source | SHA-256 |
| --- | --- |
| Android 100 MiB | `20492a4d0d84f8beb1767f6616229f85d44c2827b64bdbfb260ee12fa1109e0e` |
| Android 1 GiB | `49bc20df15e412a64472421e13fe86ff1c5165e18b2afccf160d4dc19fe68a14` |
| Windows 100 MiB | `7ebfdb543f7a9cf1367e1be1fdb00cdd8685824b18df11498379290f4b5ea763` |

### Storage, network and lifecycle

- During row 20 the operator switched off Android Wi-Fi. Android reported disconnected after 403,439,616 bytes in 74.075 s. The Windows receiver timed out at 397,213,696 bytes in 89.675 s. No temporary or completed copy remained. The two clocks have different origins. The trigger was physical link loss. The timeout was a local observation. The 15-second deadline stayed unchanged.
- Rejoining the original LAN restored the same phone address. The existing peers authenticated again. A 100 MiB Windows send completed submission in 17.750 s. Android reached verification in 17.922 s and completed in 25.442 s, including the real picker and a 577 ms publish operation. The native picker hid the app after verification. Networking stopped and the verified local save continued. The independently computed hashes matched. The file was saved in the synthetic source folder, leaving the intended separate output folder empty. Recheck destination clarity manually. Earlier assisted runs are separate.
- For row 21 the phone joined the Windows-hosted private hotspot. The Windows listener and phone endpoint moved to a different /24. The first disposable driver rejected ambiguous phone interfaces with StateError before enabling LAN. Updated only that driver to select the test interface. With discovery stopped on Windows, explicit endpoint ping, fresh search and verified download succeeded without pairing again. Windows retained its upstream Wi-Fi adapter. This exercises LAN to hotspot reassignment. A second independent hotspot-to-hotspot roam and live multicast filtering by network equipment remain unverified.
- A separate forced process exit on that network killed only the disposable Windows receiver with its exclusive sibling visible during a 1 GiB attempt. Last logged progress was 33,751,040 bytes at 6.279 s, not a terminal counter. Android reported disconnection at 34,930,688 bytes. Zero output entries remained before restart or after it. Windows reopened offline with one peer and one folder. Manual endpoint verification succeeded again. This demonstrates OS delete-on-close during staging. No startup sweep ran. A crash before arming deletion, during rename or during Android public publication can leave residue. Never sweep user folders.
- After restart on the hotspot, the reverse 100 MiB send took 38.555 s (2.59 MiB/s). Android completed in 50.607 s (1.98 MiB/s including picker and save). Peak receiver progress gap was 594 ms, timer lag 151 ms, destination operation 42 ms and publication 447 ms. The provider created a numbered sibling in the same synthetic directory as the first download. The intended separate directory remained empty. Both copies independently matched the Windows source. This shows non-replacement for this provider in this run. The reason for the folder choice is unknown. Verify destination selection explicitly in the uninstrumented UI.
- The loopback suite exercises a different trusted installation at the exact prior endpoint, denial before sending the query, a paused second read with refresh, withdrawal, revocation, cancellation or either-side shutdown, idle expiry, and repeated controller disable including overlapping calls and socket rebinding. Partial results with an offline peer are covered by controller and widget tests. Physical identity substitution and a new manual partial-results walkthrough remain unverified.
- Real NTFS collision and fault-injected short capacity, write refusal, lost publication and failed cleanup tests passed. Android instrumentation rejected a nonexistent provider after private verification. No disk was filled and no public provider crash was forced. The v5 fixture compares all existing file and peer columns, revision, grant, foreign keys and historical search. The new identity column is null. A successful Windows refresh is required to offer retrieval. The test uses synthetic records, not an installed upgrade.

### Local checks and artifacts

- Flutter 3.50.2 stable and Dart 3.14.2. Locked Pub resolution passed. No lock change. Format check covered 119 files in lib, test and tool. Analysis passed. `flutter test --no-pub -j 2 -r expanded` passed 431 and skipped two (unsupported-platform adapter on Windows and symlink creation privilege). `flutter test --no-pub test/peer -j 2 -r expanded` passed 253, included in 431. An interrupted earlier focused command did not supply the final totals. [Hosted status](RELEASE_READINESS.md#hosted-ci) is independent.
- Native AndroidJUnitRunner passed 36 tests on the physical API 36 ARM64 phone with separate, verified APK and test IDs from an external Gradle override. Two earlier attempts in a scratch copy crashed in JNI initialization during the camera suite. Flutter setup there had stopped at Windows plugin symlink creation and the generated Android registrant was absent. Rebuilt from the initialized project with registration. These failed setup attempts are excluded from passes. Do not run an ordinary connected test task over an operator installation.
- Windows x64 `flutter build windows --release --no-pub` passed. The unsigned seekspan.exe reports com.seekspan, seekspan, 1.0.0+1. SHA-256 0DE9664C11B86B3900B6776D516B7A44F42BE2E4D6FDDBC60828CF969733EE04 covers the runner alone. AOT data/app.so SHA-256 501255E040F941E627AAAFEEB6500A38DFD3EEC10EC7B5517323CDF596648488. Include all native assets and data when packaging.
- The [ARM64-only command](#local-recovery-validation-december-12-2026) with --max-workers=2 produced app-arm64-v8a-release.apk, 22,134,321 bytes. SHA-256 457A503F0FA8CEC712318C0A3566EAD85F3A3E1C9E4EA25097121ADC0CDF1191. aapt confirmed com.seekspan.seekspan, MainActivity, 1.0.0 code 1, min 24, compile/target 36 and only arm64-v8a. apksigner verified v2 with one Android Debug signer. Only Internet, multicast state, optional camera and the app-scoped dynamic receiver permission appeared. Compiled resources 0x7f100000 and 0x7f100001 resolved to the legacy and extraction rules. Shared-preference ledger and backup, DB, WAL, SHM and journal exclusions were present in each of legacy, cloud and device transfer sections.
- Both outputs contained identical decompressed Flutter notices, including the license text for every hosted Pub package. SQLite hook and CameraX library comparisons and remaining [notice requirements](../THIRD_PARTY_NOTICES.md) are recorded separately. Neither normal AOT image contained the isolated fixture marker strings checked. These are development artifacts. No public signing, version change, submission, commit, push or CI dispatch.

## Hardening audit

December 20–21, 2026. Clean base a8ecb2e, then uncommitted changes on fix/mvp-hardening. See the [finding register](SECURITY_AUDIT.md) and [acceptance checklist](RELEASE_READINESS.md#manual-acceptance). All prior milestone evidence below is historical.

### Reproducing the checks

1. Use the exact Flutter 3.50.2 and Dart 3.14.2 pair. Run `flutter pub get --enforce-lockfile`, `dart format --output=none --set-exit-if-changed lib test tool`, `flutter analyze --no-pub`, `flutter test --no-pub -r expanded` and `flutter test --no-pub test/peer -r expanded`. Final counts were 424 passed with two Windows skips and 248 passed in the peer subset. The clean baseline passed 416 with the same skips. The other-platform adapter and a privilege-dependent symlink case did not run. The 70-test focused pass preceded the later contention and cleanup regressions.
2. Use the [isolated Gradle override](#android-saf-validation) with an unused package and test package. Verify their actual IDs before installing. AndroidJUnitRunner passed 35 baseline tests and 36 after the active-lease regression. Never install over an operator package. Use separate Windows company and product names in a disposable build and check both support and cache paths before launch.
3. Build the normal entry point for Windows x64 and Android ARM64. Inspect the actual APK manifest, native libraries, compiled backup resources and signer. Use the [ARM64-only procedure](#local-recovery-validation-december-12-2026) to exclude unrelated JNI libraries while retaining version code 1. No hosted runner executed these changes.
4. Use test/peer/retrieval_test.dart for the real loopback transport and storage faults. The fast and delayed grant fixtures exercise the 256 KiB and 250 ms admissions. test/peer/sharing_test.dart includes a suspended authorization, a competing search probe and final post-encoding withdrawal. The no-withdrawal contention test failed before the fix. With withdrawal it must still deny. test/transfer_test.dart covers injected capacity and write refusal, exact 8 GiB header arithmetic, missing and extra bytes, digest errors, lost publication replies and cleanup errors. No drive was filled.
5. For physical loss timing use a disposable instrumented copy only. At a completed source write of 5 MiB, release the exact persisted tree read, confirm absence, start the stopwatch and record completed payload at denial. Attempt another search while absent. Reacquire only the same synthetic grant between samples. Keep local grant changes separate. [Results and limitations](SECURITY_AUDIT.md#android-grant-loss) include all six measured trials. No test endpoint, credential or grant is part of production.

### Host measurements

Windows 11 Home build 26300, x64 Core i5-12450H, 12 logical processors, about 16 GiB RAM, NTFS. Host benchmarks ran in Dart JIT or Flutter test mode with native SQLite 3.54.1. Disk caches, Wi-Fi signal and CPU scheduling were uncontrolled. Some scans overlapped release compilation. Results describe those runs, without an SLA or causal performance comparison.

| Workload | Samples | Observations |
| --- | ---: | --- |
| Windows enumeration, 100,000 empty files in bucket directories | 3 | Setup 21.905 s. Scans 11.926, 11.021 and 13.479 s. Median 8,385 files/s, range 7,419–9,074. |
| Native index of 100,000 files | 1 per phase | Initial 29.888 s including 11.201 s publication. Unchanged 42.355 s including 1.644 s publication. Mixed one insert, update and removal 18.561 s including 1.380 s publication. |
| Same index disk observations | 1 | Initial staging boundary 40,918,760 B. Mixed DB plus WAL 248,567,192 B before close. DB 123,166,720 B and WAL absent after close. These are boundary sizes, not peak allocation. |
| Search queued during synthetic indexed publication, 100,000 rows | 1 per phase | Initial publication 3.945 s and queued request 3.968 s. Refresh publication 629 ms and queued request 653 ms. A prior publication is retained until commit. Live peer checks are fenced during index operations. |

Latency below is median / nearest-rank p95 / maximum in milliseconds. The local B-tree benchmark uses 32 timed samples and a 50-row cap. The independent 100,000-row federated benchmark uses 20 fresh authenticated loopback calls per case with a 20-row cap. Different fixtures and page sizes prevent attributing their difference solely to TLS.

| Query shape | Local B-tree | Fresh authorized loopback |
| --- | ---: | ---: |
| Exact | 24.43 / 28.08 / 29.88 | 57.14 / 68.06 / 90.01 |
| Prefix | 1.31 / 1.73 / 2.01 | 23.84 / 35.39 / 35.90 |
| Common substring | 1.16 / 1.41 / 1.45 | 22.10 / 28.89 / 40.38 |
| Absent | 21.21 / 25.82 / 26.08 | 59.36 / 84.14 / 84.17 |

Run `dart run tool/benchmark_windows_scan.dart 100000`, `flutter test --no-pub --dart-define=INDEX_SIZES=100000 tool/benchmark_indexing_test.dart -r expanded` and the two benchmark search test files under tool individually. The alternate query backends in that harness remain experimental.

### Physical release-mode measurements

Windows above and OnePlus Nord 4 CPH2661, Android 16 API 36 ARM64, same private Wi-Fi /24, no forwarding or firewall changes. ADB coordinated isolated builds, timings and independent hashes. Temporary local drivers invoked production controllers, supplied a Windows test folder and save location and recorded phase transitions. The operator used the phone picker, actual QR camera and Windows sharing UI. Drivers used the ordinary grant API and the system Android picker for saves. This was a mixed human and automated run. Shorter tests preceded a session interruption. Both apps subsequently cold-started offline with their 29 indexed entries and one peer intact.

Each selected root held 24 numbered text files, an empty Unicode file and 1, 10, 100 and 1,024 MiB fixtures with the first byte set to 42 and the rest zero. Both peers denied unshared search. With search only each returned 20 then 4 hits, without download references. With retrieval enabled, 20 first-page samples per direction over fresh authenticated connections, run concurrently with a 170 ms pause between requests per client, gave 229.11 / 336.94 / 386.73 ms from Windows and 200.76 / 296.61 / 301.02 ms from Android. These are request timings, excluding rendering. Manual endpoint pings worked alongside discovery.

One successful sample per direction and size below. Time runs from the receiver's session start through entry into verification, including connection, authorization, content and trailer. The last column includes local verification, selection and publication. Picker interaction varies substantially. Compare throughput using the verification boundary. Windows Get-FileHash and device sha256sum matched for each published copy.

| Source → receiver | MiB | To verification (s) | MiB/s | Through save (s) |
| --- | ---: | ---: | ---: | ---: |
| Android → Windows | 0 | 1.030 | — | 1.051 |
| Android → Windows | 1 | 1.281 | 0.78 | 1.300 |
| Android → Windows | 10 | 3.599 | 2.78 | 3.619 |
| Android → Windows | 100 | 28.085 | 3.56 | 28.123 |
| Windows → Android | 0 | 0.325 | — | 4.972 |
| Windows → Android | 1 | 0.505 | 1.98 | 31.643 |
| Windows → Android | 10 | 3.035 | 3.29 | 9.447 |
| Windows → Android | 100 | 43.760 | 2.29 | 50.228 |
| Windows → Android | 1,024 | 230.073 | 4.45 | 244.832 |
| Android → Windows | 1,024 | 178.046 | 5.75 | 178.064 |

One earlier unmodified 10 MiB Android send took 4.887 s to receiver verification and 4.930 s through save. The different system load precludes crediting the new checks with a speedup. Android can temporarily require both the staged and public copy. Windows uses one same-folder staging object. The source files were length-extended locally with an initial byte written, then the synthetic phone set was copied over USB. Neither peak disk use nor physical 8 GiB handling was tested.

**Interruptions and negative evidence.** A receiver cancellation at 5,373,952 bytes was reported cancelled one millisecond later. The controller slot was free when its future completed. That does not time final kernel handle reclamation. A second Windows download to the same 1 MiB name verified content, failed at publication and left the original hash intact. An Android 100 MiB send stopped at 64,159,744 bytes while instrumentation started. Android networking was off on inspection. Foreground restart and explicit re-enable permitted the successful retry. The first 1 GiB Android send overlapped release compilation and tests. The sender interrupted at 302,317,568 bytes after 167.906 s and the receiver rejected incomplete framing at 302,252,032 bytes after 186.686 s. No completed copy or part remained. These phase times have different origins. A delay near the idle timeout is plausible but does not isolate provider delay, transport backpressure, policy refusal, resource pressure or scheduling. The earlier 983,040-byte incident below remains unexplained.

The lower-load 1 GiB Android-to-Windows retry reached verification in 178.046 s (5.75 MiB/s) and committed in 178.064 s. Its SHA-256 matched. The source logged 4,185 successful read-grant checks taking 10.554 s cumulatively, about 2.52 ms each. No change to deadlines or trust was needed. Success on a repeat does not clear the load-related interruption.

For the successful 1 GiB Android send, 35 samples about five seconds apart showed Windows working set 86.6–88.6 MiB and Android process PSS 76.4–85.9 MiB. For the Windows send, 43 samples showed 85.1–215.6 MiB and 74.8–82.9 MiB respectively. For the interrupted attempt, 30 samples showed 213.8–215.4 MiB and 75.4–88.7 MiB. Working set and PSS are different process-wide measures, affected by load and paging. The sampling interval can miss peaks. No claim of constant total memory follows from these runs.

**Local withdrawal on the physical link.** During separate Android sends of the 100 MiB fixture, withdrawing folder access, stopping networking and revoking the peer interrupted the sender at 12,582,912, 12,648,448 and 19,595,264 bytes respectively. The receiver rejected incomplete transfers at 12,517,376, 12,648,448 and 19,595,264 bytes. The next query after withdrawal returned unavailable. A query while the source was off reported a transport failure. Re-enabling and checking both endpoints allowed a new request. Both trust lists became empty after local revocations. After another operator-assisted camera pairing, both reported one peer, zero grants and no query results from the remote device. With a fresh search-only phone grant, the operator saw both sources in Windows Search. With phone networking off and an edited query, Windows results remained visible and the phone showed offline or unreachable. Previously published hashes remained intact. These counters describe terminal progress. The interval between an individual UI action and the final partial socket write was not independently instrumented.

## Historical testing notes

The seven application shell widget tests cover startup, navigation, responsive resizing, appearance, empty states and large-text layouts. The database tests in `test/database_test.dart` run the real worker and native SQLite against fresh on-disk files with synthetic metadata. Coverage includes schema initialization and rejection, foreign keys and cascading metadata deletion, Unicode and nullable metadata, stable IDs, concurrent requests, close and reopen, bounded paging, transactional rollback and the FTS5 capability probe.

From the repository root, run `flutter pub get`, `dart format --output=none --set-exit-if-changed lib test`, `flutter analyze --no-pub` and `flutter test --no-pub`. On Windows, Flutter needs permission to create plugin links on a fresh checkout or after a plugin change. Developer Mode provides this for a regular development shell. A shell with explicit symlink privileges also works. Flutter generates the links under the ignored `windows/flutter/ephemeral/` directory. Use `flutter test --no-pub test/database_test.dart` to run the database suite by itself.

For a native smoke test, use a temporary Flutter entry point on the target platform to resolve application support, create a dedicated synthetic fixture database there, write a root, close and reopen, confirm persistence, and record the SQLite version and FTS5 capability. A successful Windows or Android build only verifies compilation and packaging. Give the Android smoke build a separate application ID, exercise the default database path, and remove the temporary app and entry point after collecting the results.

The Windows x64 milestone smoke test loaded SQLite 3.54.1 in WAL mode, passed the FTS5 probe, and recovered its synthetic root after close and reopen. On a OnePlus Nord 4 running Android 16 (API 36, ARM64), the isolated smoke app loaded SQLite 3.54.1, initialized schema 1 in WAL mode, and passed the FTS5 probe. A synthetic root and file persisted after close and reopen. ADB confirmed the database was under the app's internal files directory and confirmed removal of the smoke package.

The packaged Android manifest and both XML resources were checked for the database, WAL, shared-memory and rollback-journal exclusions in legacy backup, cloud backup and device transfer. This check did not exercise an actual backup or transfer.

## Verified retrieval

December 20, 2026 on `feat/secure-file-transfer`, base `175ebb8`. See [ADR 0012](adr/0012-verified-retrieval.md) and the [wire format](PROTOCOL.md#file-retrieval). Flutter 3.50.2 stable, Dart 3.14.2. The old 379/221/31 counts below describe the preceding search milestone.

### How to reproduce

Use two disposable release installations with separate data and credentials. Never point a test installation at the operator's regular index. Compare both public keys, pair normally and confirm the two choices separately on each source. Try the same request before enabling retrieval. Use a private hotspot, foreground apps, one synthetic root per device and a different empty destination. Select each item in Search, then follow the [save workflow](../README.md#download-a-verified-copy). Compare independent SHA-256 values on the source and final destination with Get-FileHash and Android sha256sum. For negative cases, record the first and terminal byte counts and list only the synthetic outputs. Inspect Windows .part cleanup and any provider residue. Reset networking after the Android picker.

The two isolated copies used a separate Windows application support/cache name and a separate Android ID. A temporary harness selected the Windows synthetic index folder, timed phase transitions, issued regression queries and recorded status codes. ADB coordinated the Android UI, installation, inspection and hashing. Traffic used Wi-Fi. Pairing and permissions came from production screens. No injected certificates, trust records, SQL grants, forwarding, firewall changes or personal folders. Positive tests used production Search, Transfers and both native pickers. The measurements come from instrumented release builds with development signing on Android.

### Physical results and timings

Windows x64 NTFS and OnePlus Nord 4 CPH2661 Android 16 API 36 ARM64 on the operator-confirmed controlled hotspot. Windows classified Wi-Fi as Public. No link rate or peak memory measurement. One successful observation per size and direction, uncontrolled caches and host load. Fixture bytes were synthetic. Independent hashes matched for all six files, including the 100 MiB restart. A 21-byte file with a Unicode basename and an empty file also saved with matching names and hashes on the phone.

| Receiver | MiB | Total s | Total MiB/s | Active s | Active MiB/s | Setup ms | Verify ms | Save ms |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Windows | 1 | 10.559 | 0.095 | 2.072 | 0.483 | 1064.3 | 1.3 | 7.6 |
| Windows | 10 | 9.173 | 1.090 | 2.383 | 4.196 | 879.3 | 0.7 | 13.2 |
| Windows | 100 | 24.605 | 4.064 | 18.511 | 5.402 | 672.8 | 0.6 | 13.3 |
| Android | 1 | 22.244 | 0.045 | 0.930 | 1.075 | 557.8 | 31.3 | 185.7 |
| Android | 10 | 52.679 | 0.190 | 3.974 | 2.516 | 749.3 | 22.7 | 196.3 |
| Android | 100 | 28.412 | 3.520 | 21.367 | 4.680 | 238.3 | 59.1 | 440.2 |

Total runs from the Download or Retry action to local success, including the operator or automation waiting in the picker. Active excludes the selection phase on the receiving platform, including Windows stage creation or Android picker handoff. Setup runs from connecting to the first receiver write. It includes the handshake, authorization, opening and initial delivery. Verify measures receiver finalization after EOF, including Android stage sync. Both incremental hashes run during I/O. Save measures the final flush and rename on Windows or provider creation, copy, sync and read-back on Android. Rates use binary file size divided by elapsed time. None measures raw Wi-Fi speed. Budget one file of temporary storage on Windows and up to two copies including public output on Android.

The first Android reads of the 1 and 10 MiB samples aborted before any complete chunk reached Windows. Device traces localized the failure to a ctime change on first read. The table uses successful retries. The subsequent positional probe fix was exercised with the 100 MiB fixture. Cancelling that Windows download at 22,216,704 bytes left no .part or final copy. The sender observed interruption at 22,282,240 bytes. The difference illustrates buffering. A separate Windows picker cancellation created no output.

Run `flutter test --no-pub --dart-define=SEEKSPAN_LARGE_FIXTURE=true test/peer/retrieval_test.dart -r expanded` for the optional 1 GiB case. Two Windows debug host runs using a length-extended zero-filled NTFS file and actual loopback TLS completed in 74.131 s (13.81 MiB/s) and 100.917 s (10.15 MiB/s, final code). Time from connecting to first write was 20.2 and 84.3 ms, final verification took 0.27 and 2.75 ms and publication took 55.8 and 67.4 ms respectively. This exercises 16,384 chunk reads, native I/O and hashing. It does not measure the phone or LAN. Buffer bounds follow from one awaited 64 KiB operation per direction, a fixed trailer and partial-write readiness. TLS and OS buffers are additional.

### Search regression

After the planner change, both isolated sources indexed 1,000 synthetic files. Each client measured 20 first-page requests per query with fresh authenticated connections, 150 ms between requests. Page cardinalities were 1, 20, 20 and 0. Each cell gives the lower median, nearest-rank p95 and maximum in milliseconds, rounded to one decimal. Every p95 stayed below 500 ms for this fixture.

| Requester | Exact | Prefix | Substring | Miss |
|---|---|---|---|---|
| Windows | 201.2 / 280.1 / 314.3 | 227.0 / 261.1 / 281.9 | 226.3 / 253.8 / 464.0 | 232.3 / 315.5 / 342.9 |
| Android | 113.6 / 153.5 / 160.6 | 137.0 / 195.2 / 197.2 | 138.1 / 196.7 / 202.5 | 138.2 / 189.2 / 191.5 |

Each source denied retrieval with a fabricated reference for a real search-only hit. Confirming retrieval separately made downloads available. Both local and remote results remained usable.

### Physical interruption checks

The later disposable release builds used the existing pairing, grants and synthetic files. A local Windows driver reused the previously selected test destination. It invoked normal production search and transfer operations, networking shutdown, sharing withdrawal with restoration of the observed grant through SharingService, and final test-peer revocation. The Android fixture injected a release of its own real persisted read during an active pull. Neither driver was built into the production artifacts. The final API 29 capability gate was added separately and verified by build and a search-only regression test. The physical sessions predate that guard.

| Action on synthetic data | Observed result |
|---|---|
| Pull Android empty file and Unicode name to Windows | Both saved and independently hashed correctly. The same cases passed with the phone receiving through its picker. |
| Move Android source away after search | No bytes, unavailable. Restored the synthetic source separately. |
| Existing Windows target | One attempt under concurrent builds ended with a framing failure at 983,040 bytes. The next attempt verified all 1 MiB, failed at publication, preserved the original hash and left no temporary file. The cause of that first interruption was not isolated. |
| Disable Windows networking while sending | Interrupted after 2,293,760 sender bytes, 2,228,224 receiver bytes. Listener shut down and successfully rebound. |
| Withdraw Windows grant and immediately restore | Both reported 2,228,224 bytes. Durable read-back showed withdrawal then restoration. Old result retry unavailable with zero bytes. |
| Android source loses persisted read at 5 MiB | Actual grant absent, later live check interrupted at 8,978,432 bytes. An additional 3.5625 MiB passed during the detection window. An immediate retry returned unavailable with zero bytes. This is an elapsed-time policy with no fixed byte bound. |
| Abruptly stop the Android receiver process | Windows interrupted at 6,029,312 bytes. Reopening preserved trust. This tested a broken connection, without disconnecting the hotspot. |
| Revoke the peer on Windows while sending | Windows recorded 2,162,688 bytes, Android 2,097,152. Pin removed, retry interrupted at zero. |

No interrupted transfer reported a completed save. The original destination digests still matched. All three disposable Android packages and the generated phone fixture tree were removed. The pre-existing apps were preserved. No OS settings revocation, physical power loss, competing local writer during SAF creation, provider crash during public save or physically full volume was tested. The observed ctime behavior and occasional interrupted transfers warrant more repeated-device testing.

### Local validation and gaps

- Dependency resolution, formatting, analyzer and the final host suite passed. **416 passed, two skips** on Windows. The non-Windows adapter check was inapplicable and one symlink test lacked the creation privilege. The dedicated **244 peer tests** also passed separately. An earlier run under build load failed a QR denial test. The final runs used two concurrent test workers.
- The [retrieval tests](../test/peer/retrieval_test.dart) run production loopback TLS, temporary SQLite, native NTFS and real worker sessions. Cases include hard links, junction substitution, stale IDs, matching-metadata replacement, overlapping requests, a held open, writer exclusion, a 15-second stall and cancellation. A controlled second read holds the source after the first 64 KiB so the test can withdraw and re-grant, revoke, remove the root or disable networking. It asserts no subsequent application chunk and no publication. A late provider mutation error is injected. See [coordinator and widget tests](../test/transfer_test.dart) for injected space, write, picker, save, checksum and framing failures, retry, progress and responsive layouts.
- **35 Android instrumentation tests passed** on the OnePlus in separate debug packages. [Transfer coverage](../android/app/src/androidTest/kotlin/com/seekspan/seekspan/storage/SafTransferTest.kt) uses controlled cursors and grants plus real private staging, a missing provider and system hashing. The release exercises above cover the real SAF provider.
- Windows x64 and Android ARM64-only release builds passed. The normal Flutter APK can include extra JNI ABIs. Use the [Gradle split procedure](#local-recovery-validation-december-12-2026). Inspected package com.seekspan.seekspan 1.0.0+1, minimum 24, compile and target 36, arm64-v8a only, verified v2 Android Debug signer. Permissions are INTERNET, CHANGE_WIFI_MULTICAST_STATE, CAMERA and the package-specific receiver permission. No broad storage permissions. All six SQLite and ledger exclusions were present for legacy, cloud and device transfer. Distribution signing and a restore test remain outstanding.
- Reviewed the pinned Ubuntu 24.04 workflow and Windows guards. Local host commands ran on Windows. Hosted CI and a Linux runtime were not run.

## Live federated search

### Reproduction and coverage

Use [the walkthrough](../README.md#search-across-devices) with isolated identities, separate app data and a private LAN. Put a common file, device-specific file, Unicode PDF and at least 21 numbered text files in Shared. Put one marker in Private. Index both. Confirm pairing without grants denies both ways. Grant search only for Shared in each direction, check exact names and literal fragments, filter by extension, load another page and repeat after restart. Test an offline peer, renewed discovery, a manual Check and address changes. Withdraw during a query, then repeat after Android loses a persisted read. Local history should survive. A grant on a parent can expose a nested folder, so keep the fixtures as siblings.

- [Protocol tests](../test/peer/search_protocol_test.dart) split UTF-8 packets at every boundary and test size, shape, IDs, route isolation and invalid metadata. [Loopback tests](../test/peer/sharing_test.dart) use two independent temporary SQLite workers and production TLS with synthetic identities. They pause the final storage probe **after framing** a real result, then withdraw, regrant, advance revision, remove, disable, revoke or deny live access. Assertions inspect the caller's actual reply or disconnect. Storage is injected except in explicitly native tests.
- [Controller and widget tests](../test/federated_search_test.dart) inject responses, errors and timing. They cover two-worker scheduling, cancellation, stale replies, deadlines, retention, source ordering, manual scope changes, a 1280 × 860 light desktop and a 340 × 760 dark layout at 1.75× text. The existing local tests still cover appearance and navigation.
- December 20, 2026 on Windows x64, branch `feat/federated-search` based on `eb66eb9`, Flutter 3.50.2 stable, Dart 3.14.2. Package resolution, format, analysis, 379 Flutter tests and the separate 221-test peer subset passed. Two Windows skips cover the alternate-platform adapter and a symlink without creation privilege. Android instrumentation on the OnePlus Nord 4, ARM64 Android 16 API 36, passed 31 tests. Two initial temporary debug builds/runs crashed in libdartjni without Flutter's generated plugin registrant. Restoring the generated file and using the ARM64 test build resolved it. No native source change.
- The production Windows x64 release and ARM64-only Gradle release succeeded. Inspection verified com.seekspan.seekspan, 1.0.0+1, min 24, compile/target 36, v2 Android Debug signature, INTERNET, CHANGE_WIFI_MULTICAST_STATE, CAMERA and the package receiver permission. The packaged legacy backup, cloud and device-transfer rules each exclude the database, WAL, SHM, journal and both SAF ledger files. No backup restore or distribution-key signing test. Ubuntu 24.04 CI uses the same SDK and host commands. Hosted CI was not run.

### Physical LAN observations

A separate release-mode entry point on each platform used temporary Windows app directories and a distinct Android package. The operator selected two actual SAF folders, paired the apps through Devices and controlled sharing and networking. The driver indexed the synthetic NTFS folders, checked the production controllers and native probes, and recorded counts and timings. No trust rows were provisioned through ADB. This was a mixed manual and instrumented test, not a full human walkthrough of every search interaction.

Both devices indexed 1,000 Shared files and one Private file. Both returned uniform denial before sharing. During setup a one-file Windows selection exposed the marker instead of the intended 1,000-file selection. After the operator switched folders, Windows denied during withdrawal, then returned the intended set. The measured restart run checked the local grant count, the ID of the 1,000-file folder and search-only status on each side. Both apps retained pairing and indexes and started offline.

- Both directions returned the unique filename, duplicate and Unicode PDF. Both excluded the unshared marker and returned no result for an incompatible extension. Two 20-row remote pages had 40 distinct IDs. Rapid edits ended at the common query with two results from two sources. Combined pages grew from 50 local + 20 remote to 100 + 40.
- A directed address Check succeeded on Android. The early Windows attempt failed while the phone was unavailable. Windows recovered through discovery. Neither a physical IP reassignment nor a multicast-disabled manual-only run was performed.
- A disposable Windows driver committed withdrawal between framing and the final admission check. Android received denial twice. The phone then released its actual test SAF read through the adapter. Windows received denial and Android still returned one historical local hit. With Windows networking stopped, the phone reported a partial answer with the local hit. Both listeners shut down. This exercised a controlled release, not settings-driven provider revocation. No file data field, open operation or retrieval route was used. No independent packet audit was performed.
- The initial release copies predated a send-drain correction for large replies. The repeat used that correction and preceded the final scoped query planner hint. Host tests and production release builds include the hint. Physical performance is therefore evidence for the instrumented run only. Disposable credentials, indexes, Android packages and fixtures were removed.

### LAN measurements

Both apps were on the same private Wi-Fi /24. Each side used a pinned fresh connection for each request. Four query types in the listed order, 20 successful first pages each way per type, 115 ms between samples, simultaneous bidirectional activity and some host build activity. Times in ms are median / nearest-rank p95 / max from client dispatch through decoded reply, excluding merge and UI. Bytes are UTF-8 JSON bodies. No claim about a population percentile or steady-state reused connections.

| Query | Windows → Android | Android → Windows | Bytes |
| --- | --- | --- | --- |
| Exact common text name | 211.2 / 245.9 / 246.0 | 142.5 / 171.0 / 190.7 | 80 |
| Numbered prefix | 196.9 / 235.8 / 497.5 | 146.5 / 180.4 / 189.7 | 1518 |
| Internal fragment | 219.8 / 260.9 / 279.3 | 112.2 / 133.2 / 142.9 | 1518 |
| Miss | 235.6 / 274.5 / 309.6 | 131.2 / 155.9 / 164.2 | 9 |

The repeat was below the proposed 500 ms p95 in all eight cells. In an earlier phone-to-PC run exact p95 reached 827.3 ms with max 1,374.1 ms. That earlier outlier had no phase breakdown. One combined controller sample per device, including the 250 ms debounce, saw first rows / completion at 260 / 482 ms on Windows and 286 / 434 ms on Android, measured by polling at 5 ms. These are state changes, not rendered frame timings.

Instrumented phase snapshots include the ten setup/functional queries as well as 80 benchmark requests per client. Values in milliseconds are upper middle / nearest-rank p95 / max. Owner samples include both exact and broad queries. The owner repository interval includes worker queueing, SQL and mapping. The exchange includes server work. The components overlap and their percentiles cannot be added.

| Phase | Windows | Android |
| --- | --- | --- |
| TCP, 90 outgoing each | 7.58 / 37.36 / 82.36 | 9.14 / 23.96 / 38.53 |
| TLS, 90 outgoing each | 22.65 / 30.80 / 43.19 | 22.26 / 39.42 / 44.11 |
| Exchange after TLS, 90 each | 183.86 / 221.67 / 472.42 | 101.83 / 156.71 / 172.25 |
| Initial authorization, 90 inbound each | 7.31 / 10.79 / 12.18 | 33.73 / 43.05 / 48.68 |
| Scoped repository, 90 each | 3.09 / 6.29 / 27.43 | 11.01 / 17.78 / 23.59 |
| Projection and framing, 90 each | 0.13 / 0.57 / 0.81 | 0.32 / 1.55 / 2.29 |
| Final check through submission, 90 each | 6.80 / 9.88 / 11.08 | 24.34 / 33.54 / 48.88 |

Android live authorization took more time than its repository lookup. Two additional repository-side revalidations also run. Keep the security checks. Profile provider scheduling and long-tail network stalls before considering pooling. One-way wire time, render time and timing during publication were not isolated. Production intentionally suspends peer eligibility while the coordinator is busy.

### Windows loopback scaling

Run `flutter test --no-pub tool/benchmark_federated_search_test.dart -r expanded`. The synthetic generator publishes numbered text names via the real worker, uses injected available storage, and compares ordered IDs over real loopback TLS. Each cell is 20 requests, median / nearest-rank p95 / maximum **microseconds**, using 20-row first pages and 105 ms pacing. Local measurements use the owner repository. Loopback includes the full authenticated request. This isolates scale from physical Wi-Fi and native provider effects.

| Rows | Query | Local µs | Fresh loopback µs | Body bytes |
| --- | --- | --- | --- | --- |
| 1000 | Exact | 899/2611/3148 | 16042/31182/31550 | 77 |
| 1000 | Prefix | 964/1260/1273 | 14492/19959/20202 | 1418 |
| 1000 | Substring | 806/1226/1314 | 12536/15519/18591 | 1418 |
| 1000 | Miss | 693/925/957 | 12379/18679/23334 | 9 |
| 10000 | Exact | 1258/1599/1974 | 10602/11879/13482 | 77 |
| 10000 | Prefix | 747/1254/1353 | 9782/11929/12052 | 1418 |
| 10000 | Substring | 748/1046/1104 | 9589/11741/13282 | 1418 |
| 10000 | Miss | 1374/2035/2164 | 9775/11154/12679 | 9 |
| 100000 | Exact | 14455/16692/17931 | 23685/25760/26397 | 77 |
| 100000 | Prefix | 763/1310/1466 | 9566/10284/10306 | 1418 |
| 100000 | Substring | 695/968/1050 | 9177/10613/10921 | 1418 |
| 100000 | Miss | 15502/16657/17301 | 23719/24585/27120 | 9 |

Before selecting the covering filename index explicitly, 100,000-row prefix loopback p95 was 276,253 µs. The repeat measured 10,284 µs. Host load varied between runs. This change applies only to the scoped read plan and leaves all grant predicates, ranking, publication, worker and durability settings intact.

## Folder sharing

### Repeating the checks

Run `flutter test --no-pub test/peer` and the full host suite. The [sharing tests](../test/peer/sharing_test.dart) use temporary SQLite, independent synthetic identities and real pinned loopback TLS. Only a trusted inbound ping supplies the short-lived test context. That ping fixture sends no results. See the separate [search endpoint tests](#live-federated-search). The [editor checks](../test/peer/sharing_screen_test.dart) use an offline registry, the real database worker and simulated storage. The [migration tests](../test/peer/trust_storage_test.dart) cover v4 preservation and rollback on a v5 DDL collision.

For physical checks, use disposable installations with two synthetic folders each. Leave ordinary app identities untouched. Run the [manual pairing workflow](#production-pairing) and compare complete keys. Check zero grants on each device. Configure search only for A and confirmed retrieval for B. Restart both, re-enable and authenticate. With an isolated integration driver, inspect decisions locally via the inbound ping test hook and assert the SQL scope. Release only the fixture's own read for B on Android. Check historical local search, live denial and the unaffected A result. Disable both listeners, withdraw A offline, remove B and verify cleanup. Grant A again, revoke the peer and verify deletion. Re-pair from fresh offers. Both sides must start with zero grants and still ping. Remove only the disposable packages, credentials, databases and synthetic files.

### Local validation on December 16, 2026

Windows x64, branch `feat/secure-device-pairing`, base `ab134af`, Flutter 3.50.2 stable and Dart 3.14.2. The earlier pairing counts below predate the QR work. ADR 0009 was already assigned to QR pairing. See [ADR 0010](adr/0010-peer-root-sharing.md).

| Check | Observed result |
| --- | --- |
| Host | Package resolution, formatting of 98 files in lib and test, static analysis and Git whitespace checks passed. 323 passed and two skipped in the full Flutter run. The non-Windows guard and Windows symlink creation privilege account for both skips. The separate peer run passed 174 tests, included in the full count. |
| Storage and authorization | Native NTFS fixture, missing and protected roots, SQLite migration and rollback, tombstones, ownership rebind, restart, directional grants, both ranking branches, narrow filters, overlap, expiry, fresh pairing and offline withdrawal. Real worker saturation and termination. Triggers, suppressed replies, suspended access probes and simulated grant loss exercise deterministic failure paths. No power failure was induced. |
| UI | 1280 × 860 light and 340 × 720 dark at 1.75× text on the narrow layout. Confirmed search and retrieval, cancellation, keyboard focus and Escape, unavailable folders, offline withdrawal, invalidated trust and unconfirmed persistence. These were widget tests. |
| Android instrumentation | 31 passed on the connected OnePlus Nord 4, Android 16 API 36. The isolated ARM64 debug and test packages used an external Gradle ID override. Added a directory-only SAF probe test with Android cursors and controlled provider responses. |
| Two physical devices | A Windows Flutter test host with disposable DPAPI storage and a separate Android debug app with protected credentials used real LAN public exchange, dual approval, exact pins, mutual TLS and ping in both directions. A local driver compared both full public fingerprints out of band before approving. Two synthetic NTFS folders and two user-approved SAF trees passed indexing, local search, zero initial grants, separate A and B policies, cold restart, scoped decisions, offline withdrawal, root removal, revocation and fresh pairing. A controlled release removed B's real persisted Android read. Two local hits remained and only A was eligible internally. No peer received any search data. Both temporary packages and fixture files were removed. |
| Release | Windows x64 release and the [ARM64-only Gradle build](#local-recovery-validation-december-12-2026) passed. APK version 1.0.0 code 1, package `com.seekspan.seekspan`, ARM64 only, minimum 24, target and compile 36. Verified v2 signature with the existing Android debug certificate. Manifest permissions cover internet, multicast, camera and the package receiver. Packaged XML excludes the database, WAL, SHM, journal and both SAF ledger files in legacy, cloud and device transfer. |
| CI | Inspected Ubuntu 24.04, pinned Flutter and platform guards. No hosted job was run. Device and release checks are local. |

The physical driver was temporary and outside the shipping app. The final probe timeout and UI refinements were validated on the host after that run. No manual release UI walkthrough, camera pairing rerun, settings-driven permission loss, backup restore, release-key signing or wire-level data operation was performed in this milestone.

## QR pairing

### Physical acceptance procedure

1. Use two test installations with no personal data. Build Windows x64 and Android ARM64 as below. Keep the Windows release directory together. Confirm the APK package and signature before installation. Never clear another installation to work around a signature mismatch.
2. With either device hosting a private hotspot and the other connected to it, open **Devices** on both. Expect networking off, no camera permission prompt and no camera activity. Use **Connect a device** on both the laptop and phone. If networking is off, confirm Turn on. When multiple connections are offered, choose the hotspot on its host and Wi-Fi on its client. These must be distinct private IPv4 addresses on the same /24. Avoid Public firewall access. TCP and directed UDP 47281 must be reachable. Multicast is optional.
3. Confirm a readable black-on-white code and countdown in both themes. Cancel and reopen. Refresh. On Android decline permission and check manual fallback. Reopen and grant camera while in use. Aim at the current code. Check torch if offered. Background the phone, return and check that networking stopped. Reopen explicitly. Check camera release on exit and after one scan.
4. Check that both keys and peer labels are shown and approval is disabled until comparison. Reject the first request and check neither list changed. Repeat, letting a code expire for five minutes including approval time. Try a stale invitation using a controlled synthetic fixture. Never save a live code or use a gallery.
5. Start fresh. Compare every group on both screens against the other device's **This device** key. Reject a mismatch. Check both boxes. Press **Approve pairing** on Windows, **Confirm pairing** on Android and **Finish pairing** on Android. Both should show local success. Press **Done** and use **Check** in both directions after selecting the current peer address. A missing final reply can be retried before expiry. Inspect both lists after an interruption. Revoke a one-sided record on its owner before trying again.
6. Reopen both apps. Check offline trust, enable networking, and authenticate without another scan. Revoke on Windows, check denial on the phone, revoke there too and require a fresh pairing. Test the manual alternative. No list of filenames, remote search or retrieval should be available. Repeat without internet, on ordinary Wi-Fi and with the hotspot roles reversed where supported.

### Local validation record

On December 14, 2026, the final local review added tests for clock rollback during issuance, terminal expiry before cleanup, stale claims after refresh, rapid UDP rebinding, a port held by another socket and a silently ignored revocation update. Expiry tests use controlled clocks. Refresh tests exercise loopback sockets. One test holds the UDP port through the initial bind and releases it on the next event turn. The new invitation must reach verification without granting trust. A second test keeps the port occupied and requires presentation to fail with no active invitation. The Android instrumentation run passed all 30 tests on the OnePlus, including a check that a closed scanner cannot attach another preview observer. Camera permission results and decoded test frames in that suite are synthetic.

On a controlled Windows laptop hotspot, an isolated Flutter live widget driver used separate application storage, real Windows and Android identities, the displayed Windows QR and the physical OnePlus Nord 4 camera. The user handled camera positioning and permission. The driver compared all 16 groups in each direction from the actual widgets, operated the approval controls and checked trust and both authenticated pings. Android camera service reported connect and disconnect. The fixture exercised refresh, cancellation, restart without a rescan, withdrawal, denied reuse, manual rejection, fresh manual pairing and both ping directions. An additional authenticated partial request received zero response bytes on withdrawal. A malformed public identity was rejected. The driver and its synthetic storage are outside the shipping application.

The earlier driver-assisted camera run used isolated debug builds.

**Human-operated release pairing passed.** The operator confirmed successful pairing through the actual Windows laptop and OnePlus Nord 4 interfaces using the phone camera to scan the Windows QR code in the isolated release apps.

**Remaining physical checks** include completely offline pairing, optical scans in both themes, camera denial and recovery, rescanning consumed, expired or refreshed codes, cancellation on each device, and human-operated release revocation, reconnection and re-pairing. The report also leaves clock changes and alternate hotspot roles unverified. Loopback tests use real TLS, temporary SQLite and an existing explicit loopback endpoint constructor. They cover substitution, expiry, claim races, failures and re-pairing. Widget tests cover both themes and simulated scanner errors. Instrumentation uses a synthetic rotated, padded luminance plane, checks permission outcomes and exercises pause and disposal. [Protocol](PROTOCOL.md#qr-bootstrap-v1) · [Decision](adr/0009-qr-pairing.md)

## Production pairing

### Release procedure

1. Use a controlled personal hotspot, two authorized devices and disposable test data. Keep the real app package and existing user data intact. Use isolated installs for clean-storage tests. Build the normal Windows release and Android ARM64 release from `lib/main.dart`. Install and launch without injecting any peer records or test DER. Use ADB only for installation, launch, instrumentation and inspection. The lab below is a separate test and cannot establish production acceptance.
2. Check Devices starts with local networking off even after a prior enabled run. **Show fingerprint** must leave it off. Enable and select the correct private IPv4 address on each. Both addresses must be distinct and in the same /24. Test while both applications are visible. Discovery should display unverified addresses. Repeat through **Enter address** when multicast is unavailable.
3. Use **Exchange public identities** on both within 45 seconds. Compare every group directly to the opposite screen's **This device** value. Deliberately leave the comparison unchecked and confirm approval is disabled. Reject a mismatch and cancel a separate attempt. Never approve a mismatch. Repeat with verified values. Approve on one only, check both trusted lists stay empty, then approve on the second and finish on one. Confirm the local row on both screens.
4. Select the current endpoint and use **Check** in both directions. Confirm recent authenticated status. Restart both applications. Confirm both trusted lists survive with no online claim. Re-enable, repeat the check, switch controlled hotspots if possible and verify the previous listeners stop. Re-select the current addresses and verify both directions again.
5. Interrupt confirmation, retry the same attempt while live, and check both lists on restart. Revoke with the peer offline. Confirm denial after re-enabling and after restart. Revoke any surviving record on the other screen. Re-pair only after fresh comparison and approval. Disable explicitly and verify no listener, multicast lock or new advertisements remain. Repeat while hiding and closing the apps. Exercise local indexing and search with synthetic folders only.
6. Check Windows Firewall before the test. If a prompt appears allow only an approved Private profile for this executable, limited to the selected interface, address and expected peer. TCP 47281 serves authenticated traffic, UDP 47281 carries temporary public offers, UDP 5353 carries discovery. If only broad or Public access is available, decline and move to an approved network. Never disable protection or forward ports.

The shipping manifest requests INTERNET for sockets and CHANGE_WIFI_MULTICAST_STATE for [Wi-Fi multicast reception](https://developer.android.com/reference/android/net/wifi/WifiManager.MulticastLock). The bounded Kotlin worker acquires the lock only while browsing and releases it on stop, startup failure or engine detach. Interface polling needs no network-state listener. [Android local network permission](https://developer.android.com/privacy-and-security/local-network-permission) documents Android 16's optional restriction and temporary NEARBY_WIFI_DEVICES path. On target 36 normal LAN access uses INTERNET. Android 17 enforcement for target 37+ will require ACCESS_LOCAL_NETWORK runtime handling for this direct approach. Test refusal, revocation and recovery before targeting 37. No permission workaround or background service is included.

### Automated coverage and actual results

Local Windows x64 run on December 13, 2026, branch `feat/secure-device-pairing` at base `f4a5bfe`, Flutter 3.50.2 stable, Dart 3.14.2. No dependency, application ID or version change. Dependency resolution, formatting of all 84 Dart files in lib and test, analysis and whitespace checks passed. The full Flutter run passed 245 tests with two skips (non-Windows adapter on Windows and insufficient privilege to create the symlink fixture). The `flutter test --no-pub test/peer -r expanded` run passed all 96 peer tests. The totals overlap.

| Layer | Evidence |
| --- | --- |
| Public identity | Synthetic in-memory stores with real Pointy Castle P-256, signature checks, DER reconstruction and native certificate parsing. Includes malformed and oversized bundles, algorithm and fingerprint changes, self, expiry, inconsistent keys, renewal and a missing-key witness. Windows DPAPI retains its native test. |
| Pairing and authorization | Real loopback UDP offers, TCP, TLS 1.3 and SQLite under separate installations. Tests include one-sided approval, cancellation, remote rejection, expiry, replay, wrong leaves, missing client, multiple clients, idle deadline, endpoint replacement, concurrent confirms, restart, socket invalidation, offline withdrawal and fresh re-pairing. A test reuses a previously successful client context against a revoked server-side pin with a second valid peer. This exercises the outcome without asserting a TLS ticket was negotiated. |
| Failure injection | Drop a valid commit response at the application boundary before origin persistence, then reconnect to the restarted responder. Abort SQLite writes with triggers. Simulate expiry with a controlled monotonic clock. These are controlled failures, separate from process kills or power loss. |
| Persistence and UI | Real SQLite v3 fixtures preserve IDs, folded filename search and run history. A conflicting table forces transactional rollback. Narrow dark-theme widgets at 1.6× text exercise gating, cancellation and confirmed offline revocation. The widget fixtures supply public candidates or seed repository state. The controller tests substitute multicast and use actual loopback sockets. Existing scanner and search tests use synthetic fixtures. |
| Android | All 26 instrumentation tests passed on the OnePlus Nord 4 in a separate debug package using the documented external Gradle ID override, including Keystore, SAF and the real acquire, duplicate acquire, release and reuse cycle. Removed both fixture packages. The wrapper used the Android Studio JBR for the process. |
| Release artifacts | Windows x64 release built and launched. Devices showed networking off and an empty trust list. The normal Flutter Android ARM64 command produced a package with extra support ABIs. The [ARM64-only wrapper](#local-recovery-validation-december-12-2026) produced a verified v2-signed split using the existing development signing setup. Package `com.seekspan.seekspan`, version 1.0.0 code 1, min 24, target/compile 36. The merged manifest and APK have the two network permissions and the app-scoped AndroidX receiver permission. Packaged legacy, cloud and device-transfer XML excludes both SAF ledger variants, SQLite and WAL, SHM and journal. No backup restore performed. |
| Physical release | The ARM64-only release was installed in place on the OnePlus and cold-launched. The existing installation was preserved. The desktop release was run from the Windows build output. No personal scans, firewall changes or router changes. The pairing exercise below used disposable debug installs. |
| CI | The Ubuntu 24.04 workflow pins the same SDK and commands. New portable tests use loopback and temp storage and need no native Android service. Real Windows tests retain platform guards. Hosted CI and Linux execution were not run. |

### Physical two-device UI automation, December 13, 2026

The Windows x64 laptop hosted the controlled hotspot. OnePlus Nord 4 CPH2661 Android 16 was a Wi-Fi client. The dedicated debug test build ran a temporary Flutter live widget test with the real Seekspan app, controllers, credential stores, discovery, UDP offer, TLS, authorization and SQLite repositories. Separate Windows product storage and the temporary Android package isolated both installations. Compared hashes for all 65 files under lib and the Android production Kotlin directory against the working tree. All matched. No test runner or control path was added to the shipping app.

The test driver read the rendered Text widget values through each test process's private checkpoint and compared all 16 local fingerprint groups against the other screen's candidate groups, in both directions, before allowing the test to tap the checkboxes and approval buttons. ADB installed, launched, inspected and synchronized the Android fixture using empty continuation markers. It provided **no identity, key, pin, certificate, trust row or approval payload**. The apps exchanged the public offers themselves over the hotspot. The driver required the two independently observed values and the real approval UI. This was automated synthetic verification, with neither a human visual comparison nor a trust change in the user's release profiles.

| Phase | Observed |
| --- | --- |
| Fresh, both visible | Both started off. Viewing the fingerprint stayed offline. Enabling on the selected interface resolved the other device on both screens. The approval button was disabled before comparison. Cancel on Windows and Reject on Android left both lists empty. A fresh exchange matched all groups, both UI approvals succeeded and Finish pairing on Windows populated both lists. Both checks succeeded. |
| Cold restart | Both lists and counterpart fingerprints survived. Networking started off. Both rediscovered and authenticated. Windows revoked, the next Android check failed and Android then revoked its own row. |
| Second cold restart | Both lists were empty. A new exchange, fresh full comparison and both approvals restored pairing. Both authenticated checks succeeded again. |
| Manual addressing and active withdrawal | After another restart, both used Enter address and both checks succeeded. An extra test-only Android client used its existing verified credentials and pin to open TLS and write just the first 24 bytes of a ping. During Windows UI revocation the socket closed after 1,311 ms measured from client handshake completion with zero application bytes, before the three-second idle deadline. The next Android UI check failed. Both rows were withdrawn. |
| Negative import and local regression | A separate bounded test datagram changed the deviceId field of the Android public offer. The real Windows import reported an invalid identity and installed neither a pending nor trusted peer. The Windows test substituted a picker result pointing only to a one-file synthetic NTFS directory. Add folder, publication and Search returned the expected synthetic file. The Android Index and Search screens reopened empty. The Android physical SAF picker and a new device scan were not repeated. |
| Shutdown | After explicit disablement, both controllers reported no listener or active discovery. Windows had no listening TCP or UDP service socket. Android socket inspection returned no matching listener with limited netlink access. Android Wi-Fi diagnostics recorded completed lock durations. The disposable Android package and Windows synthetic credentials and database were removed. |

No mid-pairing physical hotspot or IP reassignment was performed. Loopback tests cover endpoint changes and a different key occupying the same address and port. Physical power interruption, Android 16 opt-in restrictions, Android 17, actual backup restoration, TLS ticket negotiation and a human release-to-release run remain unverified. The original isolated lab results below are separate evidence.

## Peer foundation

The following material records the earlier diagnostic milestone. Current production permissions, pairing and evidence are above.

Run `flutter test test/peer -r expanded`. Identity tests exercise isolated stores, duplicate initialization, corruption, lost replies, storage failure and a public P-256 vector exported by Windows .NET ECDsa. Windows also runs real current-user DPAPI against temporary storage. The Android instrumentation test re-encodes the same SPKI with Java KeyFactory and recomputes its digest. Devices tests exercise explicit loading, error retry, disposal and read-only channel replies.

Discovery tests pass actual DNS-SD packets through a fake datagram link and clock. They cover privacy, resolution, self, duplicate and incompatible records, address change, expiration, goodbye, failed and interrupted startup, late events, cache eviction, network change and manual endpoint validation. The transport suite runs real loopback TCP and TLS with throwaway in-memory credentials. It covers missing and wrong clients, issuer and hostname mismatch, same-key renewal, explicit bounds, idle peers, malformed authenticated input, cancellation, port rebind and correlated replies. A separate fake-clock test advances the TCP deadline before loopback connect completion. It does not simulate link loss on the real hotspot. No fixture private keys belong in source or test reports.

### Permissions and network setup

- Use only two authorized devices on a private LAN or controlled hotspot. Verify both IPv4 addresses and the chosen interfaces immediately before testing. Use a shared /24 and two unused high ports. Do not authorize other devices. Windows can label a personally controlled hotspot Public. Retain firewall protection. If policy blocks inbound traffic, use an approved private network with a Private-profile exception restricted to the test executable, selected interface, local address, phone address and chosen TCP port. For mDNS limit UDP to port 5353 on that interface. Remove exceptions afterwards. No firewall, profile or router settings were changed during these runs.
- The Android project retains min API 24 and target/compile API 36. In this historical run debug declared INTERNET and CHANGE_WIFI_MULTICAST_STATE for the [multicast lock](https://developer.android.com/reference/android/net/wifi/WifiManager.MulticastLock). Acquire for active browsing and release on stop, startup failure or plugin detach. Interface enumeration uses Dart sockets. No network-state, location, Bluetooth, storage or accessibility permission was added. The historical foundation release had neither networking permission. No opt-in test or manifest change should affect the installed user app.
- [Android local network protections](https://developer.android.com/privacy-and-security/local-network-permission) describe the deprecated Android 16 opt-in using `RESTRICT_LOCAL_NETWORK` and temporary `NEARBY_WIFI_DEVICES`. On an isolated test device expect direct LAN sockets to fail under that restriction without a grant. Android 17 enforces the new runtime `ACCESS_LOCAL_NETWORK` permission for target 37 and higher, including inbound, outbound, multicast and NSD operations. Review applicable system pickers or add consent, denial and revocation handling before enabling direct production networking. Never silently broaden network scope or lower TLS requirements. This run used the normal Android 16 configuration.

### Repeat the isolated lab

1. Run `flutter pub get`, then `flutter build windows --debug -t tool/peer_lab.dart`. Use the [external Gradle init script pattern](#repeating-the-picker-smoke-test) with the exact disposable application ID `com.seekspan.peerlab.fixture`. From `android` run `.\gradlew.bat --init-script <fixture.gradle> "-Ptarget=tool/peer_lab.dart" "-Ptarget-platform=android-arm64" :app:assembleDebug :app:assembleDebugAndroidTest`. Verify both APK output metadata files name that package and its `.test` companion before installing on the authorized phone. Run `adb shell am instrument -w com.seekspan.peerlab.fixture.test/androidx.test.runner.AndroidJUnitRunner` before launching the lab.
2. Run the Windows Debug executable and `adb shell am start -n com.seekspan.peerlab.fixture/com.seekspan.seekspan.MainActivity`. Keep both foregrounded. The harness creates a synthetic key and a fresh certificate. It waits for explicit private commands, with a five-minute process timer checked between commands. No listener starts at launch. Each process writes `peer.out` in its app cache. Initial state `ready` includes the public DER in base64, public ID, process nonce and initialization microseconds. Read each file locally through the current Windows account or authorized USB `run-as`. Confirm different IDs, close both processes, reopen and compare IDs. Discard the old certificates and nonces.
3. Supply two manually verified endpoints and the other fixture's exact public DER. The following PowerShell example assumes one authorized Android device, ADB on PATH and two fresh ready states. Substitute only the selected addresses. Each line sent to a fixture starts with its own current nonce. Neither discovery nor the network supplies the pin.

```powershell
$package = 'com.seekspan.peerlab.fixture'
$cache = Join-Path $env:LOCALAPPDATA 'com.seekspan\seekspan'
$win = Get-Content -Raw -LiteralPath "$cache\peer.out" | ConvertFrom-Json
$phone = (adb shell run-as $package cat cache/peer.out) | ConvertFrom-Json
if ($win.state -ne 'ready' -or $phone.state -ne 'ready' -or $win.id -eq $phone.id) {
    throw 'Check both isolated fixture processes.'
}
$w = '192.168.10.11:47281'
$a = '192.168.10.12:47282'
function Send-SeekspanFixtureCommand([string]$desktop, [string]$mobile) {
    $line = "$($phone.session) $mobile"
    if ($line -notmatch '^[a-zA-Z0-9+/. =:\-]+$') { throw 'Invalid command' }
    [IO.File]::WriteAllText("$cache\peer.next-in", "$($win.session) $desktop")
    Move-Item -LiteralPath "$cache\peer.next-in" -Destination "$cache\peer.in"
    adb shell "run-as $package sh -c 'echo $line > cache/peer.next-in && mv cache/peer.next-in cache/peer.in'"
}
Send-SeekspanFixtureCommand "start $w $a $($phone.der)" "start $a $w $($win.der)"
```

4. Wait for each command's `peer.out` response before sending another. Keep the original ready snapshots in memory. For example, run `Send-SeekspanFixtureCommand inspect inspect`. The `resolved` flag requires a compatible observation matching the provisioned endpoint. No observation starts a session. Run `ping` for three fresh connections per origin. Require `pong` and the expected remote `served` delta. Run `wrong` and `wrong-client` for deliberate negative tests. Both require rejection, unchanged served counters and another successful ping to rule out unrelated connectivity loss. Use `pause` to disable discovery alone and repeat `ping`. Use `restart` and check both again over several lease intervals. The `local` command checks isolated SQLite metadata insertion and local filename search without opening user storage. The transport never calls it.
5. For loss, force-stop only one fixture without a goodbye. The other must expire the observation within its lease. Relaunch and reprovision fresh certificates for further tests. Use `quit` to close sockets and timers and dispose the fixture key in memory. Verify listeners are absent. Close the desktop process, uninstall both disposable Android packages and remove only the fixture's `diagnostic.dpapi`, `diagnostic.lock`, any fixture staging or control files and the external Gradle override. Never remove `installation.*`, the production package or a user's index. Rebuild the normal debug targets with `lib/main.dart` before reusing their output directories.

### Observed December 12–13, 2026

Branch `feat/peer-networking-foundation` at base `3743320`, Flutter 3.50.2 and Dart 3.14.2. Windows 11 x64 build 26300 on a Core i5-12450H and physical OnePlus Nord 4 CPH2661 Android 16 API 36 ARM64. Both ran alternate Flutter debug builds. USB was the operator channel. TCP and mDNS used the selected Wi-Fi hotspot, with no USB forwarding. Public IDs differed, survived cold process starts and stayed the same after changing networks. Each launch issued a new test leaf.

- **Laptop hotspot, December 12.** Both resolved each other. Three fresh pings per direction succeeded and each side rejected the wrong server pin. After discovery restart a Windows observation intermittently expired while Android was still running. When the Android fixture was force-stopped, Windows dropped its previously visible observation. This simulated abrupt process loss without changing the radio. A read-only Android platform reply had also prevented buffer cleanup on the first build. Copying into owned memory fixed it. The final implementation periodically refreshes the complete record as well as querying. This topology was not repeated on the final revision.
- **Phone hotspot, December 13.** Initial mutual TLS and manual fallback succeeded, but Windows discovery stopped. Back-to-back UDP sends could return zero. The final build deferred one datagram at a time to a writable event. Windows counted nine deferred sends through shutdown and both discovery services stayed active at the sampled checks. Initial resolution took 413 ms on Windows and 4,755 ms on Android. After stopping and restarting discovery it took 306 ms and 4,919 ms respectively. Each is one observation from starting the service to a 50 ms polling check finding the exact expected address and port. Launch skew and packet scheduling are included.
- **Final phone-hosted run.** Each side served nine authenticated requests, three during simultaneous operation, three with both discovery services stopped using manual endpoints, and three with one origin at a time after discovery restart. Wrong server pins and unexpected client keys produced no successful requests. After successful follow-up calls the incoming and outgoing counts were zero. Windows quit first and Android observed its departure. Both reported listener and discovery shutdown. Windows no longer listed the selected listening socket. Android `ss` showed the port before shutdown and no matching listener afterwards, with a netlink permission warning. No additional privileges were requested. Both fixture packages and the Windows synthetic credentials were removed.
- **Local checks.** The fixture on each device opened a separate database, inserted synthetic indexed metadata and found it through local search. The host suite also ran actual NTFS enumeration, publication, reopen and mixed refresh. Instrumentation exercised SAF and recovery. No fresh physical picker or complete release UI workflow, power-loss test, backup restore, Android 16 restriction opt-in or Android 17 runtime was exercised in this milestone.

One final warm-store launch took 220 ms on Windows and 660 ms on Android from starting identity initialization to the public view, excluding certificate issuance. The following are all three sequential samples per direction from the last phone-hosted phase in milliseconds. Stopwatch intervals cover source-bound connect, TLS context setup through verified handshake, and request through validated pong and socket close. Each sample opens a new connection. These debug observations include scheduler and Wi-Fi effects, with uncontrolled power, caches and traffic. They do not estimate distributed search performance.

| Origin | TCP | TLS | Ping and close |
| --- | --- | --- | --- |
| Windows | 117.250, 116.374, 3.757 | 104.167, 101.973, 24.698 | 89.910, 112.308, 74.959 |
| Android | 39.761, 24.241, 13.825 | 25.916, 97.078, 13.767 | 184.993, 69.692, 202.220 |

Local validation passed dependency resolution, formatting, analysis and 195 Flutter tests. Windows skipped the non-Windows adapter test and lacked permission for one symlink fixture. All 25 instrumentation tests passed, including eight credential and interoperability cases. The Windows x64 and Flutter Android ARM64 release commands succeeded. As before, the standard APK included JNI libraries for additional ABIs. The [existing ARM64-only wrapper procedure](#local-recovery-validation-december-12-2026) also passed. APK inspection confirmed only arm64-v8a in the split, `com.seekspan.seekspan` version 1.0.0 code 1, target 36 and no internet or multicast permission. Signature verification passed with the existing development signing configuration. The pinned Ubuntu 24.04 workflow was reviewed. Platform-independent tests require no device, Windows DPAPI tests have a guard and the same Flutter commands ran locally. Neither hosted CI nor a Linux runtime was executed.

## Production local UI

The application tests use temporary, on-disk SQLite databases and injected adapters. `test/app_services_test.dart` covers schema rejection with an intact sentinel row, cleanup after coordinator setup failure, real publication and restart, interruption recovery, revoked access and owner-specific SAF compensation. `test/search_controller_test.dart` controls request completions and the debounce clock. `test/local_screens_test.dart` and `test/widget_test.dart` exercise navigation, delayed queries, confirmation, progress, cancellation boundaries, error states, shortcuts, appearance, resizing and doubled text. They can run on Ubuntu without a real picker. Native Windows tests keep their platform guards.

For a release check, build with `flutter build windows --release` and `flutter build apk --release --target-platform android-arm64`. Use a disposable local fixture with a nested folder, two suffixes, an extensionless file and over 50 matching names. Check the skippable introduction on a clean profile, restart to confirm it stays dismissed, and replay it in Settings. Verify no camera, network or picker starts from the introduction. Start with My folders → Add folder. Check staged counts, search, narrow the results and load the next page. Rename a matching file and refresh. Add more files and cancel during traversal. Reopen without rescanning. Verify the prior names, timestamp and count. Temporarily rename only the synthetic tree to simulate unavailability, then restore it. Confirm removal in My folders and compare a sorted filename, size and modification-time fingerprint before and after. This fingerprint checks metadata only.

### Windows and Android observations on December 12, 2026

Local validation on branch `feat/local-search-ui` (base `d9d509e`) used Flutter 3.50.2 stable and Dart 3.14.2. Package resolution, formatting, analysis, Windows x64 release and Android ARM64 release passed. Flutter reported 134 passing and two skipped tests. Windows skipped the other-host scanner check and lacked symlink creation privilege for one fixture. The Ubuntu 24.04 workflow and its pinned SDK were inspected. Hosted execution was not run. The physical workflows used successive release builds, including reopening the same index with the final builds. No smoke UI or test flags were used.

- Windows x64 release, local NTFS. The native picker accepted the 4,003-file tree. Progress included a staging event with 827 discovered and 795 staged. Search found nested files, advanced from result 50 to 51 and isolated the extensionless name. After a rename and refresh, the old name disappeared and the new one appeared. Adding 65,000 files and cancelling during a refresh retained 4,003 published files and the prior timestamp. After closing and reopening the release app, a query returned those persisted results with a cancelled-run indication. A subsequent complete refresh published 69,003 files. F3 focused Search from Index while a refresh was in progress. Previous results stayed visible until publication. Maximizing preserved the query. Ctrl+F passed the widget test but did not reliably activate via Windows automation. With 69,003 files, one automated keypress and capture showed matches by 1.063 s including a deliberate 640 ms wait and automation overhead. This is a single upper bound, not a measurement of first paint. Confirmed removal emptied Index and cleared search results. The 69,003-file metadata fingerprint was unchanged.
- OnePlus Nord 4, CPH2661, Android 16 ARM64. The release app used the real system picker and read grant for a 112-file synthetic primary-storage folder. Search, scrolling, Load more and the extensionless filter worked. A rename and addition appeared after refresh (113 files). A further 1,700 files published. Cancelling a subsequent refresh after 95 staged observations retained 1,813 files. After force-stop and launch, search returned the retained name and a new refresh published 1,814 files without a picker. Renaming the root outside the app made refresh report the folder unavailable while the prior timestamp, count and search result remained. This simulated an unavailable directory. No OS grant was revoked manually. After restoring the synthetic tree and installing the final release over the existing package, a refresh succeeded without reauthorization. A query during that refresh returned a prior result. Confirming removal emptied Index and cleared the same query. The 1,814-file metadata fingerprint was unchanged. Both synthetic trees were deleted separately after verification. All eight Kotlin instrumentation tests passed separately with the debug APK. The release APK uses the existing development signing configuration.
- The existing search benchmark passed all three corpus sizes. On the 100,000-file Windows host fixture, the nine production first-page p95s in milliseconds were exact 12.378, prefix 0.666, common 0.602, rare 13.507, one character 0.854, two characters 0.657, extension 0.937, miss 18.888 and Unicode 0.731. An indexed publication occupied the worker for 2.068 s and the queued search took 2.080 s. These are repository timings from the [existing procedure](#local-filename-search). They exclude the 250 ms debounce, layout and painting. A widget test holds a reply through three seconds of virtual time and verifies the newer input remains editable. No device frame rate, memory bound or visible latency percentile was measured.

## Windows scanner fixtures

Run `flutter test test/file_scanner_test.dart test/windows_file_scanner_test.dart --reporter expanded`. The adapter suite uses a fresh NTFS temp directory for each test. It covers metadata and filename rules, empty and deep trees, failed roots, private directories and hard links, hidden and offline attributes, path rejection, cancellation, backpressure and repeat scans. The ACL test uses an actual temporary NTFS deny rule and restores it at teardown. The removal and replacement tests change entries after the worker has read a native directory page and before it opens the affected entries. The junction fixtures cover an escape, a cycle, junction ancestry and replacement during traversal. The offline attribute fixture exercises the exclusion policy without a real cloud provider.

The Windows-only suite is skipped on other hosts. The shared suite there checks that the adapter reports unsupported platform without loading Windows DLLs. The Windows symlink fixture reports a skip if the OS denies creation. The application-factory regression replaces the storage provider with synthetic paths, opens the actual default SQLite database there and checks that the scanner excludes it and the synthetic app cache without optional paths. Native scanner tests run the adapter on Windows, whereas Flutter Windows and Android build commands check application compilation and packaging.

## Android permission recovery

Run `flutter test test/saf_reconciliation_test.dart test/app_services_test.dart test/android_file_scanner_test.dart` on a Flutter test host. The tests use real temporary SQLite files and a controlled channel. They seed interrupted operations on either side of commit, suppress successful insert and delete replies, refuse a later read, abort a delete, simulate a missing read, and exercise restart, contention, scoped search invalidation and shutdown. These tests simulate interruption. They do not kill an Android process.

Run both `SafStorageTest` and `SafRecoveryTest` using AndroidJUnitRunner in the disposable package described below. Recovery tests use actual private preferences, synthetic URIs and injected grant calls. They cover lease contention across managers, pre-existing reads, shared ownership, duplicate claims, malformed records, lost markers, stale tokens, failed commits, release failure and an exception immediately after OS release. Recreating a manager in these tests shares the Android process cache.

### Local recovery validation, December 12, 2026

On `fix/local-permission-lifecycle` at base `76fa15d`, Flutter 3.50.2 stable and Dart 3.14.2 passed package resolution, formatting, analysis and the Windows host suite. The final run passed 149 tests with two skips, the non-Windows adapter check and an NTFS symlink fixture without creation privilege. This includes native NTFS publication, search, restart and mixed refresh. No production Windows UI acceptance run was repeated. The earlier Ctrl+F limitation remains open.

Windows x64 release and `flutter build apk --release --target-platform android-arm64` succeeded. The latter packaged the Flutter app and SQLite for ARM64 but included JNI support libraries for other ABIs. For an ARM64-only APK with the original version code, the Android wrapper also succeeded with `-Ptarget=lib/main.dart -Ptarget-platform=android-arm64 -Psplit-per-abi=true -Pforce-version-code-ignoring-abi=true :app:assembleRelease`. The host’s JAVA_HOME pointed to a missing JDK. The wrapper used Android Studio’s bundled JBR for this process. Package inspection verified `com.seekspan.seekspan`, version 1.0.0 code 1, arm64-v8a only, and both ledger exclusions in the three backup rule sets. Signature verification passed with the existing development signing setup.

The Ubuntu 24.04 workflow pins the same Flutter version and runs dependency resolution, format, analysis and Flutter tests. The new channel and SQLite tests are platform independent. Windows fixtures keep their guards. Hosted CI was inspected only. It does not run device tests or release builds.

### OnePlus Nord 4 recovery run, December 12, 2026

A temporary alternate Dart entry point and external Gradle init script produced separate ARM64 debug and instrumentation packages. All 17 Android instrumentation tests passed on the CPH2661, Android 16. The host ran the following additional checks against two synthetic files, one nested, under one dedicated primary-storage tree. The production package stayed installed and was never used for testing.

1. Use the real picker with a fresh index owner and database scope. Verify a pending intent and an actual persisted read. Before inserting the root, issue `adb shell am force-stop` for the isolated package. Cold-start `AppServices` and verify zero roots, no pending cleanup and no persisted read.
2. Register through the coordinator, publish both names, force-stop and cold-start. Check access, count and both search results. Pick the same tree under a second owner. Releasing that claim must retain the registered owner's read.
3. Record the removal intent, delete the synthetic SQLite root and verify the read and pending operation still exist. Force-stop before native release. Cold-start and verify the same empty, cleaned state as in step 1.
4. Register and publish again. Release the fixture owner through the adapter, verify actual OS read absence and an unauthorized refresh, then cold-start. Verify the unavailable state and both historical hits.

All four checks passed on the final recovery build. The registration and removal interruptions were real process stops at deliberately held boundaries. The grant loss was a controlled release by the test app, without a settings-driven revocation. The two file SHA-256 hashes matched before and after. Both temporary packages, the fixture, entry point and Gradle override were removed. A live configuration change with the picker open, power loss, a real backup restore and a malicious provider were not exercised. An optional x86-64 emulator build could not fetch the SQLite asset due to a TLS handshake failure. The ARM64 device run used the cached verified asset.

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
| SQLite integration | Cover completed and interrupted refresh transactions, verified removals and unreadable subtrees. An incomplete refresh must preserve previously published rows and their timestamps. Future search and peer results must respect current grants. Run the basic search suite with FTS5 unavailable and repeat it with FTS5 enabled if that backend is adopted. |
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

## Transactional indexing

The host suite uses real SQLite files. It checks full-row preservation and the root success timestamp after scanner, permission, cancellation, malformed-data, staging and publication failures. SQLite abort triggers exercise rollback after a staged insert and after publication has already changed files. A controlled worker error exercises actual worker termination. A repository wrapper suppresses a committed reply and terminates the worker, then verifies durable success on reopen. This last test injects a reply failure. A competing service must fail to open while the owner is active. The v1 migration fixture checks the original IDs, and an intentional DDL conflict leaves schema version 1 and its data intact.

Run the following pair separately to exercise abrupt application-process termination with a committed staging batch. Use the same unique name in both invocations. The first Flutter command reports an unfinished test because its test process exits with code 73 without closing SQLite. The verifier must pass in a fresh process. It checks the prior file ID, metadata and root timestamps, interrupted run and empty staging. It cleans up the generated directory. This tests process death between transactions. The SQL rollback and lost-response tests cover different boundaries. Power loss during disk flush was not exercised.

```powershell
$fixture = '--dart-define=INDEX_CRASH_FIXTURE=seekspan-crash-' + [guid]::NewGuid().ToString('N')
flutter test tool/index_interruption_test.dart -r expanded $fixture
flutter test tool/index_interruption_test.dart -r expanded $fixture --dart-define=INDEX_CRASH_VERIFY=true
```

### Android coordinator smoke

Build `tool/android_index_smoke.dart` as a **separate disposable package** using the isolated Gradle setup above or a temporary project copy. Keep the repository's package ID unchanged. Supply a numeric suffix and create a fresh `Documents/SeekspanIndexFixture<suffix>` on the device with three empty files, `nested/keep.txt`, `remove.txt` and `z-old.txt`. Build for android-arm64 with the following define, substituting the same suffix.

```text
--dart-define=INDEX_FIXTURE_TREE=content://com.android.externalstorage.documents/tree/primary%3ADocuments%2FSeekspanIndexFixture<suffix>
```

Open the smoke app and confirm that exact tree twice in the system picker. The duplicate attempt parks a native session on the same tree so compensation reports busy. The harness closes the session, retries the claim release, and checks that the first owner still has read access. It fills the 64 worker slots with reads, confirms overflow and submits the first refresh before yielding. Wait for “Initial and reopen passed.” Change `nested/keep.txt` to three bytes, remove `remove.txt`, rename `z-old.txt` to `z-renamed.txt`, and create `added.txt`. Signal the debug harness with `adb shell run-as <fixture-package> touch cache/seekspan-index-fixture-ready`. It checks insertion, update, deletion and the retained ID, releases its own SAF claim, retries, and compares the entire queried published set. The database lives in a temporary private cache directory. Remove the disposable package and synthetic files after the run.

**Observed on the OnePlus Nord 4, Android 16 ARM64.** The actual picker, initial index, close/reopen, mixed refresh, stable ID and owner release checks passed. This was controlled permission loss between scans. The Kotlin suite exercised revocation during an injected provider query, shared ownership and active leases. All eight instrumentation tests passed. The first multi-ABI debug build encountered a TLS failure fetching an unused 32-bit SQLite asset. Targeting the phone's ABI used the cached upstream ARM64 asset. The December 12 regression repeated the smoke on the final implementation. The retry retained the original owner, queue admission succeeded, and the final owner's release removed the disposable package's persisted read. The isolated APK and synthetic tree were removed after validation.

### Competing process and cancellation regressions

On Windows, the final review ran the interruption harness with one unique fixture name across three processes. Start the owner with the usual fixture define and `--dart-define=INDEX_CRASH_HOLD=true`. Wait for `owner-ready` in its synthetic temp directory. From a second copy of the same checkout, run the harness with the same fixture define and `--dart-define=INDEX_CRASH_CONTEND=true`. Separate build directories avoid a Windows test DLL-sharing conflict. The contender must receive SQLite BUSY or LOCKED. The owner checks its run is still active and the staged row is intact, creates `owner-verified`, then exits without cleanup. Run the usual verifier in the third process. The contender and verifier passed. A host test also pauses a real coordinator after staging, attempts a competing open, then resumes through successful publication.

Cancellation is tested at the final authorization check and at entry to the publishing phase. A cancellation issued after request submission receives the SQL rollback result on an injected publication failure. A separate test holds back the success reply after COMMIT, switches the connection to read-only and cancels. Durable lookup returns the original successful counts. The worker-exit variant verifies lookup after reopen. These hooks control submission and delivery boundaries without interrupting an SQLite instruction.

### Windows end-to-end benchmark

Run `flutter test tool/benchmark_indexing_test.dart -r expanded` on local NTFS. Select sizes with `--dart-define=INDEX_SIZES=1000,10000,100000`. The benchmark creates zero-byte text files in nested buckets of 100 and places the private SQLite directory under the selected tree to exercise its exclusion. Each scenario checks reconciliation counts and the visible file count. It also cancels a refresh after staging, closes and reopens the database, and checks persisted metadata. The normal suite separately exercises the production scanner factory, including support, cache and custom database-parent exclusion.

The total wall clock starts at refresh dispatch and ends at terminal delivery, excluding fixture creation and changes. Staging is cumulative elapsed time awaiting stage calls including worker communication. Publication is timed inside the worker from transaction entry through COMMIT. Total time includes native traversal, authorization checks, both isolate boundaries and staging. Disk measurements sum the database and sidecars immediately before publication and just after completion. They sample logical file lengths at those two boundaries. Each mixed refresh adds, changes and removes one file.

### Measured results

Windows 11 x64 build 26300, Core i5-12450H (12 logical processors), 15.7 GiB usable RAM, WD PC SN740 SSD, local NTFS. Flutter 3.50.2, Dart 3.14.2, SQLite 3.54.1, WAL and synchronous FULL. The table is one complete Flutter test-host run of the uncommitted milestone on base `fb54b0e`. Each size used a fresh database and one sample per scenario. OS caches, antivirus, power management and background load were uncontrolled. These are development measurements. An earlier exploratory initial index of 100,000 files took 41.94 s while builds were active.

| Files | Refresh | Total s | Staging s | Publication s | Files/s | DB + sidecars after staging, MiB | After publication, MiB |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1,000 | initial | 0.523 | 0.138 | 0.040 | 1,913 | 1.03 | 1.81 |
| 1,000 | unchanged | 0.359 | 0.109 | 0.019 | 2,783 | 2.91 | 3.11 |
| 1,000 | mixed | 0.281 | 0.097 | 0.013 | 3,563 | 4.82 | 4.82 |
| 10,000 | initial | 2.889 | 0.859 | 0.442 | 3,462 | 5.89 | 19.14 |
| 10,000 | unchanged | 2.748 | 0.779 | 0.247 | 3,640 | 19.14 | 19.14 |
| 10,000 | mixed | 2.792 | 0.808 | 0.213 | 3,582 | 19.16 | 19.16 |
| 100,000 | initial | 9.849 | 2.473 | 2.608 | 10,153 | 29.24 | 167.80 |
| 100,000 | unchanged | 7.869 | 2.478 | 0.604 | 12,709 | 167.80 | 167.80 |
| 100,000 | mixed | 7.782 | 2.367 | 0.617 | 12,850 | 167.80 | 167.83 |

At 100,000 files, the initial publish occupied the worker for 2.608 s. Ordinary repository reads submitted to the worker during that interval must wait. The same directory's mixed refresh changed two current rows and removed one. It still enumerated the entire tree to establish coverage. Sampling after staging and commit measures storage high-water marks including earlier WAL pages. It does not isolate staging-table bytes or the peak during commit.

### SQLite file lengths in the final regression

On December 12 the Windows benchmark repeated the 100,000-file scenario on a fresh synthetic NTFS tree. Lengths below are bytes. Each file was sampled independently. The worker used its normal exclusive locking, WAL and synchronous FULL settings throughout. There was no manual checkpoint or vacuum. The cancelled attempt between mixed publication and clean close staged one bounded batch.

| Boundary | Database | WAL | SHM |
| --- | ---: | ---: | ---: |
| Initial publication | 90,025,984 | 85,778,432 | absent |
| Unchanged refresh | 90,025,984 | 85,778,432 | absent |
| Mixed refresh | 90,054,656 | 85,778,432 | absent |
| Immediately before clean close | 90,054,656 | 85,778,432 | absent |
| After clean close, before reopen | 90,054,656 | absent | absent |

Reopen verified the published count and the updated file size. No on-disk SHM file was present at the sampled boundaries. The measured WAL length includes reusable capacity and does not indicate how many frames still need checkpointing.

### Milestone validation

The initial milestone passed dependency resolution and the Windows host Flutter suite (92 passed, two skipped). After the final regression changes, formatting of lib, test and tool passed, Flutter analysis reported no issues and the full Windows host suite passed 94 tests with two skips. One test covers unsupported hosts and one synthetic symlink required a Windows privilege unavailable to this run. The separate Windows benchmark passed all three size cases. The abrupt-exit verifier passed in a fresh process. Windows x64 and Android ARM64 production release builds succeeded. The physical SAF smoke and eight Android instrumentation tests are described above. The pinned Ubuntu workflow and platform guards were inspected. Hosted Ubuntu CI was not run.

## Local filename search

Run `flutter test tool/benchmark_search_test.dart -r expanded` from the checkout. The Windows x64 Flutter test host used SQLite 3.54.1, exclusive worker ownership, WAL and synchronous FULL. All three sizes used fresh temporary on-disk databases. The synthetic corpus uses numbered report names with alternating CSV/TXT extensions and a Unicode prefix every seventeenth row. It has one root. The host suite separately exercises multiple roots, special characters and private fixture locators. This corpus measures one workload and one machine.

Each query had one warm-up and 32 measured sequential first-page requests per applicable backend. The table gives median / nearest-rank p95 / maximum in milliseconds and the returned page length. Timers include the isolate round trip and collecting IDs, and exclude result checking. The B-tree column uses the public search API and builds result DTOs. The full-scan and temporary trigram controls use the worker and return comparable row fields. Every measured result was checked against the same ordered IDs. The full scan filters with literal `instr` and sorts by tier, folded name and ID. The trigram prototype also checks the literal predicate. Its MATCH phrase uses the case-sensitive tokenizer on already folded names. Its postings cannot serve one- and two-scalar queries. Each database opened and published before query timing.

| Files | Query | Page | B-tree ms | Full scan ms | Trigram ms |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1,000 | exact | 1 | 1.11 / 1.65 / 2.12 | 0.57 / 1.04 / 1.55 | 0.70 / 1.21 / 1.54 |
| 1,000 | prefix | 50 | 1.78 / 3.40 / 4.67 | 1.58 / 2.81 / 2.99 | 1.27 / 2.09 / 2.29 |
| 1,000 | common | 50 | 1.20 / 1.84 / 1.91 | 1.65 / 2.22 / 3.39 | 2.17 / 3.94 / 6.33 |
| 1,000 | rare | 1 | 0.84 / 1.28 / 1.38 | 0.69 / 1.01 / 1.06 | 0.46 / 0.58 / 0.67 |
| 1,000 | one | 50 | 1.23 / 2.68 / 2.80 | 1.73 / 3.10 / 3.24 | — |
| 1,000 | two | 50 | 1.26 / 2.25 / 2.42 | 1.29 / 2.11 / 3.31 | — |
| 1,000 | ext | 50 | 1.00 / 1.77 / 5.25 | 1.03 / 1.63 / 1.67 | 1.71 / 2.29 / 2.47 |
| 1,000 | miss | 0 | 0.68 / 1.75 / 1.83 | 0.49 / 0.99 / 1.19 | 0.30 / 0.50 / 0.59 |
| 1,000 | unicode | 50 | 1.16 / 1.95 / 2.74 | 0.74 / 1.27 / 1.59 | 0.65 / 0.91 / 1.97 |
| 10,000 | exact | 1 | 1.72 / 3.01 / 4.13 | 2.79 / 3.83 / 4.33 | 1.12 / 1.64 / 1.67 |
| 10,000 | prefix | 50 | 1.34 / 1.98 / 2.08 | 3.24 / 4.84 / 4.85 | 1.30 / 2.38 / 2.49 |
| 10,000 | common | 50 | 1.34 / 2.06 / 2.46 | 9.09 / 11.68 / 12.07 | 8.28 / 17.18 / 18.27 |
| 10,000 | rare | 1 | 1.86 / 2.89 / 3.50 | 3.32 / 4.59 / 4.93 | 0.52 / 1.28 / 1.32 |
| 10,000 | one | 50 | 1.03 / 1.50 / 1.52 | 9.61 / 13.11 / 13.61 | — |
| 10,000 | two | 50 | 1.07 / 1.32 / 1.75 | 10.26 / 13.48 / 13.53 | — |
| 10,000 | ext | 50 | 1.30 / 1.97 / 3.27 | 7.60 / 8.80 / 8.88 | 10.46 / 12.70 / 12.92 |
| 10,000 | miss | 0 | 1.97 / 2.88 / 3.99 | 2.89 / 3.66 / 3.82 | 0.33 / 0.91 / 1.71 |
| 10,000 | unicode | 50 | 1.29 / 1.94 / 2.41 | 3.68 / 5.10 / 5.37 | 1.55 / 1.76 / 1.86 |
| 100,000 | exact | 1 | 11.56 / 12.54 / 12.81 | 19.21 / 26.37 / 27.97 | 1.48 / 2.55 / 2.77 |
| 100,000 | prefix | 50 | 0.94 / 1.22 / 1.34 | 22.99 / 29.63 / 32.45 | 1.06 / 1.57 / 2.10 |
| 100,000 | common | 50 | 0.60 / 1.21 / 1.54 | 67.70 / 88.17 / 103.00 | 77.15 / 93.43 / 93.53 |
| 100,000 | rare | 1 | 12.17 / 13.17 / 13.18 | 19.22 / 20.31 / 23.28 | 0.21 / 0.44 / 0.47 |
| 100,000 | one | 50 | 0.51 / 0.79 / 1.38 | 49.79 / 53.66 / 58.27 | — |
| 100,000 | two | 50 | 0.39 / 0.56 / 0.66 | 50.58 / 55.64 / 56.82 | — |
| 100,000 | ext | 50 | 0.49 / 1.18 / 1.24 | 38.70 / 43.57 / 45.79 | 56.03 / 60.00 / 62.14 |
| 100,000 | miss | 0 | 11.38 / 12.32 / 12.96 | 17.67 / 18.93 / 18.95 | 0.12 / 0.33 / 0.38 |
| 100,000 | unicode | 50 | 0.48 / 0.82 / 0.90 | 21.17 / 22.76 / 23.48 | 11.59 / 13.71 / 14.91 |

At 100,000 files the slowest observed production scenario by p95 was the rare substring at 13.17 ms. The selective prefix filled the page from the range seek. A rare substring or miss can inspect every index key. EXPLAIN showed a range search on `files_by_search_name` for prefixes and an ordered index scan for the substring branch at all three sizes. The result count is bounded and elapsed work can still grow with catalog size. The 100 ms target applies to these warm local queries. A busy worker has a different latency profile.

### Publication, storage and startup

Each size also ran against a separate v3 control database with the filename B-tree dropped. Both fixtures staged identical observations in batches of 500, used real publication reconciliation and performed a second full refresh changing one size. “Through search” includes synthetic staging, publication, and the immediately queued search reply. “Queued search” starts just before submitting publication and includes its wait. These figures exclude filesystem scanning. There is one observation per condition, in fixed order with the control first. Cache state, random opaque IDs and background load vary. Differences estimate costs and do not establish a speedup.

| Files | Index | Run | Publication ms | Queued search ms | Through search ms | DB bytes | WAL bytes | SHM bytes |
| ---: | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1,000 | Control | initial | 17.58 | 22.04 | 52.07 | 57,344 | 387,312 | 0 |
| 1,000 | Control | refresh | 5.79 | 7.04 | 19.14 | 57,344 | 552,112 | 0 |
| 1,000 | B-tree | initial | 8.12 | 9.29 | 17.67 | 57,344 | 461,472 | 0 |
| 1,000 | B-tree | refresh | 4.03 | 4.93 | 13.47 | 57,344 | 626,272 | 0 |
| 10,000 | Control | initial | 69.22 | 73.63 | 151.80 | 57,344 | 3,419,632 | 0 |
| 10,000 | Control | refresh | 47.95 | 54.88 | 145.52 | 2,428,928 | 4,161,232 | 0 |
| 10,000 | B-tree | initial | 105.87 | 108.32 | 187.19 | 3,158,016 | 4,144,752 | 0 |
| 10,000 | B-tree | refresh | 39.37 | 42.87 | 125.78 | 3,158,016 | 4,144,752 | 0 |
| 100,000 | Control | initial | 2,160.27 | 2,206.87 | 2,833.88 | 24,363,008 | 27,047,832 | 0 |
| 100,000 | Control | refresh | 382.21 | 441.74 | 899.87 | 24,363,008 | 27,047,832 | 0 |
| 100,000 | B-tree | initial | 2,255.00 | 2,269.69 | 2,699.84 | 31,653,888 | 34,381,432 | 0 |
| 100,000 | B-tree | refresh | 288.62 | 301.05 | 724.92 | 31,653,888 | 34,381,432 | 0 |

Clean-close DB sizes below include reusable pages. Sidecars contributed zero bytes after close in both conditions. The harness records an absent file as zero. The size difference estimates filename-index overhead across the whole database. Fresh-open timing includes worker start, schema creation and runtime configuration. Reopen plus the first exact query is one application-level cold observation per size. The OS filesystem cache was uncontrolled. The final column times construction of the temporary trigram postings only.

| Files | Control DB bytes | B-tree DB bytes | Difference bytes | Fresh open ms | Reopen + query ms | Trigram build ms |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1,000 | 294,912 | 376,832 | 81,920 | 9.05 | 7.19 | 3.70 |
| 10,000 | 2,428,928 | 3,158,016 | 729,088 | 14.27 | 7.64 | 25.15 |
| 100,000 | 24,363,008 | 31,653,888 | 7,290,880 | 10.16 | 15.97 | 145.14 |

On the 100,000-file fixture the B-tree added about 6.95 MiB after close. Initial publication took 2.255 s with the index and 2.160 s in the control. A search queued behind the indexed publication took 2.270 s. The mixed refresh occupied the worker for 289 ms. Earlier native scanner timings used a different corpus and include enumeration.

### Runtime evidence

The Windows fixture in `test/windows_search_test.dart` uses a real synthetic NTFS directory, native scanner, coordinator, worker and on-disk SQLite. It queries initial names, closes and reopens the index, then verifies add, rename, modification, removal and the unchanged locator's stable ID.

On the physical OnePlus Nord 4 the disposable ARM64 debug fixture used the system SAF picker and SQLite 3.54.1. Search passed after publication and reopen, the prefix query plan selected the filename B-tree, and the mixed refresh exposed the expected names and changed size. The harness retained local search observations after releasing its own grant and removed them after unregistering the root. All eight native instrumentation tests passed in a separate run. The fixture app, test app and generated shared-storage folder were removed. Production release builds exercise packaging separately.

The search and migration suite uses real temporary SQLite files on all Flutter test hosts. Tests compare literal scalar sequences with the ordered B-tree present and absent, check worker admission and failure, and inject a publication abort after reconciliation. The platform-specific Windows runtime fixture has a host guard. The pinned Ubuntu 24.04 workflow uses the same host-independent commands and bundled SQLite dependency. Hosted CI was not executed for this uncommitted change.

The final Windows host suite passed 101 tests with two skips. The standalone native NTFS search rerun passed, as did all three benchmark sizes. Flutter 3.50.2 stable and Dart 3.14.2 completed package resolution, formatting and analysis. Windows x64 and Android ARM64 production release builds succeeded.
