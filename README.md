# Seekspan

*Your files. All your devices. One search.*

Seekspan is in **early development**. The Flutter application shell opens to a search preview and includes Devices, Index, Transfers and Settings. Navigation adapts to the available width. Settings can follow the system appearance or switch to Light or Dark for the current session. The local SQLite foundation persists root and file metadata, and standalone scanners enumerate authorized Windows NTFS directories and Android document trees. The indexing coordinator publishes complete scans to SQLite. The local filename-search repository serves ranked pages from published metadata. Production folder selection, search controls, device pairing and transfers are planned for v0.1.0.

## How the MVP is meant to work

Suppose a PDF is on your Windows laptop and you want to find it from your Android phone. You select the folder on the laptop, refresh its local index and grant the paired phone access to that folder. With both apps open on the same reachable local network, the phone sends a filename or extension query. Each device searches its own index. The phone shows which device holds each match. Choosing to retrieve the PDF starts a separate transfer to a destination you select.

Each device keeps its own file locators and index. Discovery helps find an address. Pairing verifies who is at that address, and the owner's sharing choices determine which results a peer can see. The MVP is designed to run without a central service, cloud storage or user accounts.

## Run the application shell

The development baseline is Flutter 3.50.2 stable with Dart 3.14.2 on Windows x64. The Android test target is an Android 16 ARM64 device. With the Flutter SDK, Windows toolchain and project dependencies available, use these commands from the repository root to list devices and launch the Windows application.

```sh
flutter devices
flutter run -d windows
```

For Android, enable debugging on the test device and run `flutter run -d <device-id>` with the identifier from `flutter devices`. Run `flutter test` to exercise the shell and temporary on-disk SQLite databases. The manifest's `1.0.0+1` is the scaffold version. The product roadmap begins at v0.1.0.

## Local index foundation

When a caller opens the database, Seekspan stores `seekspan.db` in the operating system's application-support directory. The Index and Search previews do not open it. The database stores metadata and opaque local locators. Android's app-private index is excluded from platform backup and device transfer. Seekspan uses standard SQLite without database-level encryption. See the [schema and worker design](docs/ARCHITECTURE.md#local-index-foundation) and [dependency decision](docs/adr/0002-use-sqlite.md).

For literal matching, extension and root filters, cursor ordering and measured performance, see the [filename search decision](docs/adr/0006-local-filename-search.md).

See the [transactional indexing design](docs/adr/0005-transactional-index-publication.md) and [end-to-end validation](docs/TESTING.md#transactional-indexing).

## Windows filesystem scanner

The scanner library enumerates metadata for one explicitly authorized local NTFS directory. It streams bounded batches with progress and a final outcome. `WindowsFileScanner.forApplication()` automatically excludes the standard application-support and cache directories. Register any other directories holding Seekspan-private data. Run `flutter test test/windows_file_scanner_test.dart` on Windows to exercise temporary filesystem fixtures. The app shell still has placeholder folder selection and search screens. Application code can explicitly register, refresh and remove roots through the indexing coordinator. See the [scanner architecture](docs/ARCHITECTURE.md#windows-scanner-foundation) and [benchmark instructions](docs/TESTING.md#windows-scanner-benchmark).

## Android filesystem scanner

`AndroidStorageAccess` opens Android’s system directory picker and manages persisted read grants. `AndroidFileScanner` reads names and metadata from an authorized tree served by the system ExternalStorageProvider. The development harness exercises these APIs independently of the Index screen and SQLite. Primary shared storage has physical-device coverage. See the [adapter design](docs/ARCHITECTURE.md#android-saf-scanner) and [device test procedure](docs/TESTING.md#android-saf-validation).

## Project documents

| For | Read |
| --- | --- |
| What ships in v0.1.0 and how to accept it | [MVP scope](docs/MVP.md) |
| Planned releases through v1.0.0 | [Roadmap](docs/ROADMAP.md) |
| Components, file access and data flows | [Architecture](docs/ARCHITECTURE.md) |
| Proposed peer messages and authorization | [Protocol](docs/PROTOCOL.md) |
| Trust boundaries, threats and residual risks | [Threat model](docs/THREAT_MODEL.md) |
| Platform tests and benchmark methodology | [Testing](docs/TESTING.md) |
| Reasons for the architecture choices | [Flutter](docs/adr/0001-choose-flutter.md) · [SQLite](docs/adr/0002-use-sqlite.md) · [Federated search](docs/adr/0003-federated-search.md) · [Secure peer communication](docs/adr/0004-secure-peer-communication.md) |
| Working in this repository | [Development instructions](AGENTS.md) · [Changelog](CHANGELOG.md) · [Security reporting](SECURITY.md) |
