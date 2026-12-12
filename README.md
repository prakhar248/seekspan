# Seekspan

*Your files. All your devices. One search.*

Seekspan searches filenames on **this device**. Choose folders, refresh them manually, and search their last complete indexes on Windows x64 or Android ARM64. The local index survives restart. Pairing, cross-device search, opening files and transfers remain planned. Settings applies System, Light or Dark for the current session.

## Search a local folder

1. Open **Index → Add folder**. Windows accepts a local NTFS directory below a drive root. Avoid links, network locations, cloud placeholders and Seekspan storage. Android opens the system tree picker. Choose a local folder in device storage, select **Use this folder** and allow access. Seekspan persists read access only.
2. Indexing starts immediately. Watch files found and staged. Navigate to other screens freely. **Cancel indexing** is available until finalization. A complete refresh replaces that folder's published metadata atomically.
3. Open **Search** or press **F3** in the app. Type part of a filename. Characters such as `%` and `_` are literal. ASCII letter case is ignored. Use **All folders** to choose a folder and **Extension** for a suffix such as `txt` or **No extension**. Filters require a nonblank name query. **Load more** requests another 50 results.
4. Use **Refresh** after changing files. Cancelled, failed or interrupted scans retain the last successful metadata. A result does not verify current access or existence. If publication is unconfirmed, reopen Seekspan to check the recovered state. If access is lost, restore the folder or grant before retrying.
5. To forget a folder, choose its trash icon and **Remove folder**. This deletes its indexed metadata before cleaning up the registration’s Android claim. Files stay on disk. Removing and adding a folder again requires a fresh index.

On Android, reopening Seekspan checks for [interrupted folder changes](docs/ARCHITECTURE.md#android-permission-recovery). If Index shows pending cleanup or an unconfirmed change, use **Retry check** or reopen the app. Search remains available while folder changes are paused. A lost permission leaves the last published names searchable. To restore a missing read grant, use **Add folder** and explicitly allow the same folder again, then refresh the original registration. A duplicate selection can report that the folder is already registered. Recovery never opens the picker on its own.

## Local device identity

Choose **Devices → Show fingerprint** to create or load this installation's protected P-256 key and see the full public fingerprint. The fingerprint stays local. A failed read can be retried without discarding the existing identity. No network service starts in the normal app.

A [separate diagnostic fixture](docs/TESTING.md#peer-foundation) can advertise a temporary LAN service, resolve untrusted endpoints and exchange a mutually authenticated TLS ping between two test installations. It requires explicit test certificate provisioning. It has no file access protocol. See [identity and transport decisions](docs/adr/0007-peer-identity-and-diagnostics.md).

## How the MVP is meant to work

Suppose a PDF is on your Windows laptop and you want to find it from your Android phone. You select the folder on the laptop, refresh its local index and grant the paired phone access to that folder. With both apps open on the same reachable local network, the phone sends a filename or extension query. Each device searches its own index. The phone shows which device holds each match. Choosing to retrieve the PDF starts a separate transfer to a destination you select.

Each device keeps its own file locators and index. Discovery helps find an address. Pairing verifies who is at that address, and the owner's sharing choices determine which results a peer can see. The MVP is designed to run without a central service, cloud storage or user accounts.

## Run locally

The development baseline is Flutter 3.50.2 stable with Dart 3.14.2 on Windows x64. The Android test target is an Android 16 ARM64 device. With the Flutter SDK, Windows toolchain and project dependencies available, use these commands from the repository root to list devices and launch the Windows application.

```sh
flutter pub get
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
| Diagnostic messages and proposed pairing and authorization | [Protocol](docs/PROTOCOL.md) |
| Trust boundaries, threats and residual risks | [Threat model](docs/THREAT_MODEL.md) |
| Platform tests and benchmark methodology | [Testing](docs/TESTING.md) |
| Reasons for the architecture choices | [Flutter](docs/adr/0001-choose-flutter.md) · [SQLite](docs/adr/0002-use-sqlite.md) · [Federated search](docs/adr/0003-federated-search.md) · [Secure peer communication](docs/adr/0004-secure-peer-communication.md) |
| Working in this repository | [Development instructions](AGENTS.md) · [Changelog](CHANGELOG.md) · [Security reporting](SECURITY.md) |
