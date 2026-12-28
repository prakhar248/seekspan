# Seekspan internal evaluation builds

**Milestone 15.2 · 21–22 December 2026** · Local development artifacts only. The version, signing, installer, branding and distribution decisions below require owner approval. [Evidence](TESTING.md#internal-release-preparation) · [Open gates and operator checklist](RELEASE_READINESS.md) · [Privacy](PRIVACY.txt)

## Image text build changes

See [native prerequisites and checksums](ARCHITECTURE.md#building-the-ocr-library). Use a short checkout path on Windows. Allow CMake to download the two hash-pinned archives during a cold build. No additional installation or model download is required at runtime. Both native dependencies are linked into seekspan_ocr.dll or lib/arm64-v8a/libseekspan_ocr.so. Keep assets/ocr/eng.traineddata under flutter_assets. The staging script requires these files, the current brand asset, the model hash and the license documents. Run the [native regression and benchmark](TESTING.md#image-text) and repeat on the final signed packages. The older inventories below cover the earlier build.

## Version proposal

| Stage | Git label | Pubspec and About | Android name / code | Proposed Windows numeric file version |
| --- | --- | --- | --- | --- |
| Current development build | No new tag | 1.0.0+1 | 1.0.0 / 1 | 1.0.0.1 |
| First candidate | v0.1.0-rc.1 | 0.1.0-rc.1+10001 | 0.1.0-rc.1 / 10001 | 1.0.1.10001 |
| First stable build | v0.1.0 | 0.1.0+10100 | 0.1.0 / 10100 | 1.0.1.10100 |

Tags follow the existing v0.1.0-alpha.1, v0.1.0-beta.1 and v0.1.0-beta.2 pattern. No tags or version changes made. Reserve 10001–10099 for candidates, then allocate a fresh increasing integer for every distributed build. Move the whole range up if any earlier artifact used a higher number. Record version, signer, ABI and digest for each build.

The tested phone reports version 1.0.0 code 1. Flutter 3.50.2 normally adds 2000 for an ARM64 split, so a previous split could report 2001. This pipeline suppresses the offset for a single supported ABI. Keep codes aligned for APK and AAB, inspect generated splits and reassess before adding ABIs. Inventory every prior install and signer first. A greater code alone cannot make unrelated signing keys compatible. See [Android versioning](https://developer.android.com/studio/publish/versioning).

Windows currently derives the numeric tuple and version text from Flutter in Runner.rc. A direct reset to 0.1.0 would sort below the scaffold. The proposed migration keeps a separate, increasing numeric servicing version above the scaffold while displaying the product version verbatim in About and version strings. After approval, implement the numeric mapping explicitly, test RC suffix handling on each platform and inspect built metadata. Keep each Windows component within 16 bits. Advance the servicing tuple before overflow. Choose an installer-specific upgrade sequence and verify package identity and channel constraints separately, including a reserved fourth component if required. Do not infer MSIX or MSI upgrade behavior from the EXE. Keep CompanyName and ProductName stable because path_provider_windows uses both for app storage.

## Branding for review

![Unapproved Seekspan icon proposal](brand/seekspan-proposal.svg)

The white search lens encloses two linked devices on the existing #5146A6 indigo. The high-contrast field separates it from light and dark surfaces. Review the silhouette at 16, 24, 32 and 48 px, then check adaptive masks and monochrome rendering before generating Windows ICO and Android density assets. The current launcher images show Flutter artwork and the Windows ICO matches the SDK template. Android uses a neutral theme background at launch. Windows waits for the first frame. The in-app opening indicator is labeled. Only the Android display label and Windows caption changed to Seekspan. The concept is outside production assets.

## Build on Windows

Use a reviewed clean checkout and dedicated build account. Prerequisites include Flutter stable 3.50.2, Dart 3.14.2, Visual Studio Desktop development with C++, Windows SDK and CMake, Android SDK 36 with Build Tools 36.0.0 and Flutter's selected NDK, Android Studio JBR, PowerShell 7.4+ and Python 3.12+. Set JAVA_HOME and ANDROID_HOME. Use the existing controlled development signing setup. Keep production credentials off these workers. Resolve the pinned SDK, Gradle, Pub, Maven and SQLite hook artifacts with approved network access. Never put credentials in the checkout.

From the repository root, choose a new directory under ignored build output.

```powershell
pwsh -NoProfile -File tool/build_internal.ps1 -OutputDirectory build/internal-check
```

The wrapper checks tool versions, enforces the Pub lock, formats in check mode, analyzes, runs the host suite and package tests and builds both targets. The initial Flutter Android build prepares ignored local properties and Gradle files on fresh workers. Its general APK can contain other JNI ABIs. Only the version-preserving Gradle split is eligible. Review generated Gradle launcher provenance on a clean worker. The Gradle distribution checksum alone does not pin the whole dependency graph.

To inspect existing fresh outputs without rebuilding, run the following with the same prerequisites.

```powershell
python -m unittest discover -s tool -p test_package_internal.py
python tool/package_internal.py build/review-copy
Get-FileHash build/review-copy/*.zip,build/review-copy/*.apk -Algorithm SHA256
```

Compare both digests with SHA256SUMS.txt. Reject a partial directory after any failure. Do not upload logs, the workspace or the raw build directories. Explicit file lists and marker checks guard against mistakes. They cannot establish the provenance of arbitrary binaries. Rebuild on clean workers before candidate review. The ZIP uses sorted entries and fixed timestamps. Repackaging identical inputs was repeatable on the same tools. Byte-identical independent compilation remains unverified.

## Windows distribution

The ZIP includes seekspan.exe, flutter_windows.dll, sqlite3.dll, dartjni.dll, data/app.so, ICU data, the runtime asset manifests, two fonts, three shaders, compressed SDK notices, readable Flutter notices, the inventory and supplemental license texts, privacy and [startup instructions](WINDOWS.txt). The build-only root native_assets.json contains a machine path and is excluded. The runtime NativeAssetsManifest.json resolves sqlite3.dll locally.

PE import inspection found Windows system libraries and the x64 MSVC runtime including MSVCP140, VCRUNTIME140 and VCRUNTIME140_1. Supply the supported [Microsoft redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist) through an approved channel after terms review. dartjni.dll references jvm.dll. Neither loaded in the isolated Windows startup test. No JVM ships. Check all supported flows on a clean machine without developer tools. Keep the plugin DLL until its full usage is confirmed.

| Choice | Benefit | Required work |
| --- | --- | --- |
| ZIP | Simple internal inspection | Manual extraction, updates and prerequisites. App data stays in the Windows account. |
| MSI or signed installer | Managed prerequisites, shortcuts and repair | Define upgrade identifiers, rollback, scope and uninstall data policy. Test same-user DPAPI and storage continuity. |
| MSIX | Package identity and managed deployment | Validate publisher, certificate trust, data redirection, firewall and LAN behavior, upgrade and removal. |

Before distribution choose the publisher, signing service or protected key custody and timestamping policy. Sign selected binaries and package, verify publisher, chain and timestamp on a clean host, then hash the final bytes. See [Flutter Windows deployment](https://docs.flutter.dev/deployment/windows) and [Microsoft package signing](https://learn.microsoft.com/en-us/windows/msix/package/signing-package-overview).

## Android distribution

The application ID is com.seekspan.seekspan. Minimum API 24, compile and target 36, ARM64 only. APIs 24–28 retain indexing and search without retrieval. API 29+ needs the supported local provider for transfers. INTERNET and CHANGE_WIFI_MULTICAST_STATE support opt-in LAN activity. CAMERA is optional and requested for QR scanning. Manual pairing remains available. The package-specific receiver permission is present. Folder access comes from the system picker without broad storage permission.

The compiled legacy backup, cloud backup and device transfer sections exclude the SAF ownership preferences and backup plus seekspan.db, WAL, SHM and journal. Credentials use Android no-backup storage and Keystore protection. Test backup, restore and device transfer independently. Native ARM64 libraries are libapp.so, libflutter.so, libsqlite3.so, libdartjni.so, libimage_processing_util_jni.so and libsurface_util_jni.so.

The current release configuration deliberately remains on Android Debug. The packager verifies one v2 development signer and prints the certificate digest. Compare the exact fingerprint through a trusted channel. Debug certificates can differ by worker. Never install over an existing user application or uninstall it to work around a mismatch.

1. Inventory existing package IDs, signing certificates, versions and target devices. Decide the update path, distribution channel, key ownership, rotation, recovery, offline backups and access controls.
2. After approval, use protected production signing with a separate fail-closed build path. Reject missing inputs and any debug fallback. For direct APKs retain the app signing key. For Play App Signing distinguish the upload key from the app signing key. Coordinate signing across channels before the first release.
3. Produce the selected APK and, if approved, an AAB from the same reviewed inputs. Verify APK certificates with apksigner, the AAB signature with jarsigner and generated device APKs with bundletool and apksigner. Verify actual distribution certificates separately. Recheck permissions, backup, ABIs, notices and hashes. Test fresh install, upgrade from each supported previous signer/version and refusal of incompatible updates with disposable data. Verify index, trust, grants, permission recovery and rollback safety.

References include [Android signing](https://developer.android.com/studio/publish/app-signing) and [Flutter Android deployment](https://docs.flutter.dev/deployment/android). No production signing configuration, keys or bundle were created.

## Proposed hosted workflow

Design only. Leave existing CI unchanged. Use a separate manual workflow on a reviewed revision with contents read, no persisted checkout credentials, no release, store or OIDC permissions and no signing secrets. Pin every action including upload by reviewed full commit SHA. Reuse the validated checkout and Flutter pins from CI after review. Pin and record runner image, Android tools, JDK and Python. Use a clean Windows x64 worker for both targets so one job can compare bundled notices. Run the local wrapper, verify hashes independently, smoke-test extraction on a disposable profile, then retain only the ZIP, ARM64 APK and checksum file. Record the source SHA, tools and temporary signer fingerprint with the job.

Before enabling uploads confirm repository visibility, authorized readers and short retention. For a public repository keep output local or in an approved private store. Require manual review of final artifacts, the [acceptance checklist](RELEASE_READINESS.md#manual-acceptance) and all open gates. No workflow was added or dispatched.

## Milestone file inventory

| Area | Modified | Added |
| --- | --- | --- |
| Project and asset declarations | README.md, CHANGELOG.md, THIRD_PARTY_NOTICES.md, pubspec.yaml | — |
| Native display names | android/app/src/main/AndroidManifest.xml, windows/runner/main.cpp | — |
| Flutter screens | lib/features/devices/presentation/devices_screen.dart, lib/features/indexing/presentation/index_screen.dart, lib/features/search/presentation/search_screen.dart, lib/features/settings/presentation/settings_screen.dart, lib/features/transfers/presentation/transfers_screen.dart | — |
| Flutter tests | test/federated_search_test.dart, test/transfer_test.dart, test/widget_test.dart | — |
| Distribution and checks | — | tool/build_internal.ps1, tool/package_internal.py, tool/test_package_internal.py |
| User and release documentation | docs/RELEASE_READINESS.md, docs/TESTING.md | docs/INTERNAL_RELEASE.md, docs/PRIVACY.txt, docs/WINDOWS.txt, docs/brand/seekspan-proposal.svg |

The supplemental license file, locked dependencies, project licensing, existing CI and production icon files are unchanged. Build and test outputs stay outside version control.
