# Seekspan

<img src="docs/brand/seekspan-proposal.svg" width="88" height="88" alt="Seekspan logo">

**Find files across your devices.** Search by file name or optional image text across folders you choose, see which device holds each match, then save a verified copy over your private network. Each device maintains its own index. Local search works offline.

**Internal evaluation only.** Public distribution is on hold. Use synthetic files on a private LAN you control. [Release gates](docs/RELEASE_READINESS.md) · [Privacy](docs/PRIVACY.txt) · [Security](SECURITY.md) · [Third-party notices](THIRD_PARTY_NOTICES.md)

## Try Seekspan

| Platform | Evaluation setup |
| --- | --- |
| Windows 11 x64 | In a clean test account, verify the [internal ZIP](docs/INTERNAL_RELEASE.md) checksum, extract the entire folder and open `seekspan.exe`. Keep its DLLs and data together. Use local NTFS storage. [Instructions](docs/WINDOWS.txt) |
| Android ARM64 | Use a dedicated test device with no previous installation. Verify the APK digest and signer before installing the development build. Minimum Android 7 (API 24). Transfers and image recognition require Android 10 (API 29) or newer and supported local storage. Tested on Android 16. |

On first launch, follow the introduction or choose **Skip**. Reopen it from **Settings → Show introduction**. Neither action starts networking or asks for camera or folder access.

1. In **My folders**, add a folder. Search for a filename locally. Refresh the folder after making changes.
2. In **Devices**, pair the PC and phone. Compare both full fingerprints. On the source, use **Manage shared folders** to allow searches. Enable downloads separately.
3. Select **All available devices** in Search. Choose **Download** on an eligible match and check **Transfers** on the receiving device.

## How it works

```mermaid
flowchart LR
  A["Windows · Flutter"] --- B["Local SQLite index"]
  B --- C["Selected NTFS folders"]
  A <-->|"Direct mutual TLS 1.3"| D["Android · Flutter"]
  D --- E["Local SQLite index"]
  E --- F["Selected Android folders"]
```

Discovery supplies a possible address. Pairing binds trust to a device certificate. Each owner checks grants, runs a scoped query and returns eligible metadata. A download requires fresh authorization and an explicit destination. The receiver verifies length and SHA-256. There is no central index or cloud account.

The local database stores sensitive metadata and any indexed image text without database-level encryption. Recipients can keep earlier results and copies. Both peers must be available for live results. Automatic synchronization, general document search and internet connectivity are outside this release. [Roadmap](docs/ROADMAP.md)

**Internal validation** · Both release configurations built. See the [image text results and outstanding physical checks](docs/TESTING.md#image-text). The [previous load investigation](docs/SECURITY_AUDIT.md) left a transfer interruption unexplained. [Evidence and scope](docs/TESTING.md)

Keep both apps visible during the network transfer. Hiding either app stops LAN access. A source refresh or change to sharing can interrupt a send even if it concerns another folder. If a transfer stops, check current access, enable networking on both devices and search again. A retry starts at zero. Check the selected folder before retrying an unconfirmed save, especially on Android.

## Search a local folder

1. Open **My folders → Add folder**. Windows accepts a local NTFS directory below a drive root. Avoid links, network locations, cloud placeholders and Seekspan storage. Android opens the system tree picker. Choose a local folder in device storage, select **Use this folder** and allow access. Seekspan persists read access only.
2. Indexing starts immediately. Watch files found and prepared. Navigate to other screens freely. **Cancel scan** is available until finalization. A complete refresh replaces that folder's published metadata atomically.
3. Open **Search** or press **F3** in the app. Type part of a filename. Characters such as `%` and `_` are literal. ASCII letter case is ignored. Use **All folders** to choose a folder and **Extension** for a suffix such as `txt` or **No extension**. Filters require a nonblank query. **Load more** requests another 50 results.
4. Use **Refresh** after changing files. Cancelled, failed or interrupted scans retain the last successful metadata. A result does not verify current access or existence. If publication is unconfirmed, reopen Seekspan to check the recovered state. If access is lost, restore the folder or grant before retrying.
5. To forget a folder, choose its trash icon and **Remove folder**. This deletes its indexed metadata before cleaning up the registration’s Android claim. Files stay on disk. Removing and adding a folder again requires a fresh index.

On Android, reopening Seekspan checks for [interrupted folder changes](docs/ARCHITECTURE.md#android-permission-recovery). If My folders shows pending cleanup or an unconfirmed change, use **Retry check** or reopen the app. Search remains available while folder changes are paused. A lost permission leaves the last published names searchable. To restore a missing read grant, use **Add folder** and explicitly allow the same folder again, then refresh the original registration. A duplicate selection can report that the folder is already registered. Recovery never opens the picker on its own.

## Local device identity

Choose **Devices → Advanced settings → Show fingerprint** to create or load this installation's protected P-256 key. This works offline. An unreadable identity blocks networking without resetting storage. **Pairing shares no files or metadata.** Each owner separately decides which folders to share.

## Pair two devices

### Recommended for Windows and Android

1. Connect both devices to a private Wi-Fi network or hotspot you control. Open **Devices**. Leave networking off until ready. Select **Connect a device** on both Windows and Android. Confirm **Turn on**. If several connections appear, choose the one both devices use. The first three IPv4 numbers must match.
2. Allow camera access on Android and point the rear camera at the PC. The code expires after five minutes including approval time. Keep it private. Scanning sends a public device certificate to the displayed address. **Refresh QR**, closing the page or hiding the app invalidates the current invitation.
3. Check **all 16 groups** of each peer fingerprint against **This device** on the opposite screen. Reject any difference. Check the box on each, choose **Approve pairing** on Windows and **Confirm pairing** on Android, then **Finish pairing** on Android.
4. Choose **Done** on both. Check both lists under **My devices**. For a manual connection check use **Advanced settings** on each device. Reopen with networking off, then enable it and check again without scanning. For lost replies, retry before expiry or revoke a one-sided record before starting again. See [QR pairing and recovery](docs/adr/0009-qr-pairing.md).

The scanner processes frames locally. No internet, gallery, account or downloaded recognition model is required. For a denied camera, stale address or unsupported camera, choose **Pair manually**.

### Manual fingerprint pairing

1. Keep both apps visible on the same private IPv4 /24 you control. Open **Devices** on each. Turn on **Connect nearby devices** and confirm the connection. Networking starts off every launch. Hiding the app stops it. Navigation between screens is fine.
2. On each screen select the other device's address under **Advanced settings → Nearby · Untrusted**, or use **Enter address** with the IPv4 address and port shown on that device. Windows firewall access, if needed, should be limited to the app, private profile, selected interface and peer. Avoid Public access. [Network setup](docs/TESTING.md#production-pairing)
3. Choose **Exchange public identities** on both within 45 seconds. This sends a public certificate to the selected address. A nearby observer could identify the installation. No secret or approval is sent in this step.
4. On each screen compare **all 16 groups** under **Other device** to the other physical screen's **This device** fingerprint. Reject any difference. Check the comparison box and **Approve pairing** on both. Within five minutes choose **Finish pairing** on one.
5. Check **My devices** on both. Choose the current address and use **Check** on each side. A recent authenticated result lasts 15 seconds. On restart or after changing networks, enable networking and select the new address again. Only the verified certificate can satisfy the check.
6. If confirmation was lost, retry within the same attempt. After restart or expiry, revoke any one-sided record and pair again. Use **Remove device → Remove** to withdraw local trust even offline. A failed write needs retry before closing. Recheck the list after interruption. The other device retains its own record until revoked there.

Check both clocks on certificate errors. A renewed certificate or new key needs fresh verification. See [pairing, recovery and key custody](docs/adr/0008-production-pairing.md).

A [separate diagnostic fixture](docs/TESTING.md#peer-foundation) can advertise a temporary LAN service, resolve untrusted endpoints and exchange a mutually authenticated TLS ping between two test installations. It requires explicit test certificate provisioning. It has no file access protocol. See [identity and transport decisions](docs/adr/0007-peer-identity-and-diagnostics.md).

## Configure folder sharing

1. Open **Devices → My devices → Manage shared folders** on the device that owns the files. Expand **Advanced** to check the full fingerprint. The short device label comes from that key. Match the folder ID against **My folders** if names repeat.
2. Choose **Allow searches** and confirm to allow live searches of indexed filenames, sizes and modification times. Watch for the save message. Leave **Allow downloads** off for search only. To allow downloads, turn it on and confirm separately.
3. Every new pairing and folder starts private. Choices work in one direction. A shared parent includes its indexed descendants, even when a separately indexed subfolder is off. To keep a subtree private, leave its parent private and share narrower folders.
4. Turn off retrieval alone, turn off search to withdraw both, or choose **Stop all sharing**. You can withdraw offline or when a folder is unavailable. If a change is unconfirmed, check the saved switches and retry. Removing the folder or revoking the peer clears the associated choices permanently.

Availability is checked when the page loads. Use **Refresh permissions** to check again. A missing folder or lost local permission suspends eligibility while preserving your saved choice and local history. When access returns, that choice can apply again. Networking starts off. See [how access is checked](docs/adr/0010-peer-root-sharing.md).

## Find text in images

1. Scan the intended folder in **My folders**. For older Windows indexes refresh first. Use local NTFS or Android 10+ system local storage.
2. Open **Settings → Image text**. Select the folders to read and enable **Read image text**. Keep the app visible. Tesseract reads English locally without downloads. The index and previously recognized text remain searchable when paused.
3. Search for a literal phrase such as **Operating Systems**. Image search needs at least three characters, up to 120 UTF-16 units. File names rank first. Image-only matches show a highlighted excerpt. Refresh folders after changes.
4. For remote results update both apps. In **Devices → Manage shared folders**, allow searches and separately confirm **Allow image text searches** for the intended peer and folder. This permits excerpts even without download permission. Disable the image permission to stop sharing snippets.
5. Use **Retry failures** after restoring access or **Rebuild** to read again. Deselect a folder or choose **Remove all image text** to purge the corresponding text and image sharing permissions. Original files and file name searches remain intact.

JPEG, PNG, BMP, WebP and basic uncompressed TIFF are supported within [limits](docs/ARCHITECTURE.md#offline-image-text). HEIC, HEIF and compressed TIFF are excluded. Check progress and failure categories in Settings. Recognition can be wrong or incomplete. The local index is unencrypted. Earlier disclosures, backups and deleted pages can remain.

## Search across devices

1. [Index a folder](#search-a-local-folder), [pair the devices](#pair-two-devices) and [turn on Allow searches](#configure-folder-sharing) on the device holding the files. Repeat sharing on the opposite device for two-way search. A peer can enumerate the names in any shared index through repeated queries.
2. Keep both apps visible with **Devices → Connect nearby devices** on. After a restart, turn it back on explicitly. If discovery is slow, open **Advanced settings** and select the peer address or use **Enter address**, then **Check** for the correct device. Repeat Check if the address changes.
3. Open **Search**. Select **This device → All available devices** for local and remote results, or pick one trusted device by its fingerprint prefix. Selection sends the current query and extension to the selected peers. Further edits send after a 250 ms pause. Choose **This device** before typing private terms. Leaving Search also resets remote scope.
4. Try a nonblank filename fragment. Extension applies across devices. Folder selection is local only. Read the device status alongside each result. **Search unavailable** can mean there is no effective grant. Check sharing, storage access and indexing at the owner. A saved device is not evidence of reachability.
5. **Load more per device** adds a page from each unfinished source. Results can move as more pages arrive. At 100 per source narrow the search. **Search again** restarts after a changed index, expired page or partial response. Clearing the field stops waiting and clears results.

Only published historical observations are searched. Names may have changed. Searching alone never opens or copies file contents. Remote hits stay in memory. A peer can retain terms or metadata already received. See [ADR 0011](docs/adr/0011-live-federated-search.md).

## Download a verified copy

1. Update both devices. Transfers require Windows x64 with local NTFS or Android 10 (API 29) or newer with system local storage. On Windows, **refresh any folder indexed before schema 6** in My folders. The older index contains names but no record of which NTFS objects were scanned. The notice stays until a complete refresh supplies that evidence. Match the folder ID and last index time in the sharing confirmation with the intended folder in My folders. Pair and enable both **Allow searches** and **Allow downloads** for the intended peer and folder on the source. Keep both apps visible and online.
2. [Search across devices](#search-across-devices) and check the source fingerprint label. Choose **Download** on the remote row. If only search is available, check the source permissions, refresh its index and search again. Unsupported names, missing size or modification time and files over 8 GiB are ineligible.
3. On Windows, select a local NTFS folder. The original safe basename is used. Choose another folder if that name already exists. On Android, wait for verification, then choose a **local folder** in the system picker and allow the save. Keep space for a private copy and the final document. The provider can adjust duplicate names. Opening the Android picker turns networking off. Turn it on again for the next request.
4. **Transfers** shows progress and the last 20 sessions while the app stays open. Cancel before saving or cancel the picker. Wait for **Completed · Verified and saved** on the receiver. Sender completion only confirms submission. If saving failed, inspect the chosen folder for partial output. Retry starts again from zero. For an expired result or a changed grant, run a new search.

A verified digest confirms that the bytes match what the paired source sent. Only download from a source you trust. See [retrieval design and limitations](docs/adr/0012-verified-retrieval.md).

If a save or cleanup is unconfirmed, inspect the destination before retrying. Check for partial files and existing copies. On Android, another app or system change can remove folder access during a send. Seekspan samples the live grant at least every 256 KiB or 250 ms of active admission. Bytes already in transit can still arrive. Use the local sharing or device controls to stop future application writes immediately.

## Run locally

Use isolated test devices and accounts. Running a development build can open existing app data. See [build and packaging](docs/INTERNAL_RELEASE.md) for prerequisites.

The development baseline is Flutter 3.50.2 stable with Dart 3.14.2 on Windows x64. The Android test target is an Android 16 ARM64 device. With the Flutter SDK, Windows toolchain and project dependencies available, use these commands from the repository root to list devices and launch the Windows application.

```sh
flutter pub get --enforce-lockfile
flutter devices
flutter run -d windows
```

For Android, enable debugging on the test device and run `flutter run -d <device-id>` with the identifier from `flutter devices`. Run `flutter test` to exercise the shell and temporary on-disk SQLite databases. The manifest's `1.0.0+1` is the scaffold version. The product roadmap begins at v0.1.0.

## Local index foundation

At startup Seekspan opens `seekspan.db` in the operating system's application-support directory. The database stores metadata and opaque local locators. Android's app-private index is excluded from platform backup and device transfer. Seekspan uses standard SQLite without database-level encryption. See the [schema and worker design](docs/ARCHITECTURE.md#local-index-foundation) and [dependency decision](docs/adr/0002-use-sqlite.md).

For literal matching, extension and root filters, cursor ordering and measured performance, see the [filename search decision](docs/adr/0006-local-filename-search.md).

See the [transactional indexing design](docs/adr/0005-transactional-index-publication.md) and [end-to-end validation](docs/TESTING.md#transactional-indexing).

## Windows filesystem scanner

The scanner library enumerates metadata for one explicitly authorized local NTFS directory. It streams bounded batches with progress and a final outcome. `WindowsFileScanner.forApplication()` automatically excludes the standard application-support and cache directories. Register any other directories holding Seekspan-private data. Run `flutter test test/windows_file_scanner_test.dart` on Windows to exercise temporary filesystem fixtures. The Windows runner supplies the selection to the coordinator for authorization. See the [scanner architecture](docs/ARCHITECTURE.md#windows-scanner-foundation) and [benchmark instructions](docs/TESTING.md#windows-scanner-benchmark).

## Android filesystem scanner

`AndroidStorageAccess` opens Android’s system directory picker and manages persisted read grants. `AndroidFileScanner` reads names and metadata from an authorized tree served by the system ExternalStorageProvider. The development harness exercises these APIs independently of the Index screen and SQLite. Primary shared storage has physical-device coverage. See the [adapter design](docs/ARCHITECTURE.md#android-saf-scanner) and [device test procedure](docs/TESTING.md#android-saf-validation).

## Project documents

| For | Read |
| --- | --- |
| What ships in v0.1.0 and how to accept it | [MVP scope](docs/MVP.md) |
| Planned releases through v1.0.0 | [Roadmap](docs/ROADMAP.md) |
| Components, file access and data flows | [Architecture](docs/ARCHITECTURE.md) |
| Pairing, authenticated search and file retrieval | [Protocol](docs/PROTOCOL.md) |
| Trust boundaries, threats and residual risks | [Threat model](docs/THREAT_MODEL.md) |
| Platform tests and benchmark methodology | [Testing](docs/TESTING.md) |
| Reasons for the architecture choices | [Flutter](docs/adr/0001-choose-flutter.md) · [SQLite](docs/adr/0002-use-sqlite.md) · [Federated search](docs/adr/0003-federated-search.md) · [Secure peer communication](docs/adr/0004-secure-peer-communication.md) |
| Working in this repository | [Development instructions](AGENTS.md) · [Changelog](CHANGELOG.md) · [Security reporting](SECURITY.md) |
