# Seekspan architecture

**Status** — The Flutter shell, transactional SQLite indexing engine, local and federated filename and opt-in image text search, device pairing, local folder permissions, authenticated connectivity checks and Windows and Android scanners are implemented. The application also supports verified single-file downloads.

## Offline image text

This post-MVP extension builds on ADRs 0002, 0005, 0006 and 0010–0012. The filename B-tree remains the first three match tiers. The pinned SQLite engine now requires FTS5 with the trigram tokenizer. The v7 migration and user_version change share BEGIN IMMEDIATE. If DDL or tokenizer creation fails the transaction rolls back. Preserve the original database for recovery. Older clients reject v7.

- The singleton ocr_settings starts disabled. Selecting a root in ocr_folders enqueues its published image rows. Publication triggers maintain ocr_items for new observations and replace a job on a substantive change. File, registration and enrollment foreign keys cascade. Owner rebind or an inaccessible registration drops enrollment. Losing a search grant affects that peer independently of local processing. No recognition happens inside publication.
- Every item has a unique file ID and a private, monotonically assigned ticket. The latter is the FTS rowid and revision fence. Completed records contain state, engine, model, language, bounded text, confidence and processing time. SQLite maintains the external-content ocr_fts postings in the same edit or removal transaction. Use the ordinary root lifecycle to remove a registration. Never edit FTS shadow tables.
- AppServices owns one OcrController. A scan transition, settings change, pause or hide invalidates the current generation. One queued wakeup and one active item bound memory. A worker query claims the next due ticket from the persistent backlog. Only matching running tickets can publish. Interruption recovery occurs under exclusive ownership. Three interrupted attempts quarantine a job. Transient file failures have at most two automatic retries after 5 and 30 seconds. Bad or unsupported input stays terminal until a change, retry or rebuild. No continuous poll or Android background service. Progress during a run is sampled at one second intervals, plus state changes.
- An explicit root choice and a live platform check precede reads. The guarded WindowsStorage reader shares the scanner's protected paths. Android 10+ uses the same SafSource with a separate read-only channel and bounded worker. It checks the owner on each 64 KiB pull. EOF checks the original object. No image is staged to disk. Unknown lengths, missing metadata, legacy Windows observations and providers outside the verified reader's profile cannot be recognized. Recheck on launch, foregrounding, index updates and work boundaries. A confirmed loss removes the folder's OCR data, including while paused.
- Decode only verified JPEG, PNG, BMP or WebP signatures through Flutter 3.50.2's [asynchronous image codec](https://api.flutter.dev/flutter/dart-ui/instantiateImageCodec.html). Use first frame and codec-supported orientation. Strip alpha over white and compute luminance on the recognition isolate. Reject over 12 MiB, 8,192 pixels on either axis or 13 million input pixels. Limit the output to four million pixels. An isolate decodes the first classic TIFF directory, up to 256 tags, uncompressed 8-bit grayscale or interleaved RGB strips with orientations 1–8, up to four million pixels. Unsupported compressed TIFF and HEIC/HEIF require further codec and licensing review. HEIF availability varies by device. No deskew, orientation inference or contrast enhancement. The original file is read-only.
- A persistent Dart isolate per drain loads the packaged library and verifies the in-memory model. The C++ bridge calls TessBaseAPIInit5, the LSTM-only engine and automatic page segmentation. The monitor has a cooperative 15 s deadline. Per-page native text, monitor and image data are released even on errors. Idle, hidden or cancelled drains close the engine. An application memory warning defers work for a minute. Provider waits and active native calls can delay cancellation. Keep future language packs independently pinned and licensed. A new desktop port needs an approved file reader and build target.
- Bound the UTF-8 result to 16 KiB without splitting a scalar. Replace controls and normalize whitespace. Literal trigram MATCH uses one quoted parameter with embedded quotes doubled and an ASCII-folded substring verification. Require 3 scalars through 120 UTF-16 units for this tier. Apply root and extension filters, and for peers both search and image_text grants within the live SQL scope. Exclude all filename matches from the last tier. Continue by band, folded name and stable ID. Extract at most 160 scalars around the first occurrence only for the page. See [wire extension](PROTOCOL.md#image-text-extension) and [privacy](THREAT_MODEL.md#image-text).

### Building the OCR library

Use the repository Flutter version, VS C++ x64 tools with CMake 3.20+ and Windows SDK, Android SDK 36, NDK 28.2.13676358 and SDK CMake 3.22.1. Follow [internal packaging](INTERNAL_RELEASE.md). CMake runs automatically for Windows and via Gradle externalNativeBuild for Android. Cold builds require HTTPS access to codeload.github.com. Each archive is checked before extraction. Keep third-party sources and build caches out of Git. The build uses upstream source lists directly to avoid host library detection, training binaries, OpenMP, networking and a second set of native image codecs. A prebuilt package would also require separate reviews of two binary supply chains. The application uses an absolute DLL path beside its executable and the packaged Android SO name. No PATH or TESSDATA_PREFIX configuration is required.

| Input | SHA-256 |
| --- | --- |
| [Tesseract 5.5.6](https://codeload.github.com/tesseract-ocr/tesseract/tar.gz/refs/tags/5.5.6) | 0344a7f4dee60cb59aa3898537db71e704657e7ed5d1ab3d4abf21f15c8a6cdd |
| [Leptonica 1.87.0](https://codeload.github.com/DanBloomberg/leptonica/tar.gz/refs/tags/1.87.0) | fa2b40c5caea96d1bb93a97486262aed8731b69ce25a84a6bf5d25323e33f631 |
| [English fast LSTM](https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/87416418657359cb625c412a48b6e1d6d41c29bd/eng.traineddata) | 7d4322bd2a7749724879683fc3912cb542f19906c83bcc1a52132556427170b2 |

To update, review upstream diffs, advisories and licenses. Align the CMake version, tags, hashes, asset, runtime constants, package checks and notices. Rebuild the index for model changes. A mismatch must fail verification. Pinned inputs do not imply byte-identical compiler output.

## One index per device

Each running app owns its file grants, index, identity and list of trusted peers. A local search works with the network disconnected. A federated search asks other running apps on the reachable LAN to search their own indexes. Only an explicit retrieval sends file bytes.

```mermaid
flowchart LR
    subgraph A["Device A - Windows or Android"]
        UI["Flutter UI"]
        Query["Search coordinator"]
        Scan["Manual scanner"]
        Index[("Local SQLite index")]
        Files["Storage adapter"]
        Root["User-selected roots"]
        Peer["Peer service"]
        Transfer["Transfer manager"]
        Trust["Device identity and grants"]
        UI --> Scan
        UI --> Query
        UI --> Transfer
        Scan --> Files
        Scan --> Index
        Files --> Root
        Query --> Index
        Query --> Peer
        Peer --> Index
        Peer --> Trust
        Peer <--> Transfer
        Transfer --> Files
    end
    subgraph B["Device B - same components"]
        Other["Peer service"]
        Data[("B's own index")]
        Share["B's authorized files"]
        Other --> Data
        Other --> Share
    end
    Peer <-->|"Authenticated LAN traffic"| Other
```

The UI owns selection, consent, progress and cancellation. Dart services coordinate scans, searches and transfers. A platform adapter provides root selection, enumeration, metadata, stream access and destination creation. Kotlin or Windows C++ integrations are candidates where existing Flutter APIs fall short. The local UI uses built-in Flutter listenables. PeerTransport also serves live search and explicit retrieval.

## Local application lifecycle

`SeekspanApp` retains one initialization future across navigation, resize and theme changes. `AppServices.open` opens the database, then constructs `IndexingCoordinator.forApplication`. The worker owns migration and abandoned-run recovery before readiness. No screen repeats recovery. If initialization fails, partially constructed resources close and a path-free retry screen appears. Retry starts a new attempt without deleting the database.

The coordinator owns platform checks, scanners, registration, Android claims, run transitions and index writes. The root repository reads summaries in pages of 100 on the same worker, including published counts and the last inserted run per root (schema v3 has no run timestamp, so the query uses rowid order). Startup checks registered access serially without enumeration. A persisted Android read does not prove the tree still exists. Folder labels and warnings live in one map keyed by root ID. The UI retains no locators there. Published file reads go through `LocalSearchRepository`. `IndexedFileRepository` remains the low-level metadata API. The UI needs neither direct file CRUD nor a second worker.

The application-owned ChangeNotifiers receive operations at construction. Riverpod could manage dependency scopes and disposal in a larger graph. Here a single owner, application controllers and an explicit index mutation callback make ordering and lifetime testable without a new package, generated code or changes to theme state. The screen owns only transient UI objects such as focus and scroll controllers. The shell handles F3 and Ctrl+F through Flutter keyboard events while the app route is current and unregisters the handler on disposal. No OS keyboard hook is installed. Session progress uses the coordinator's existing ValueListenable. Leaving Index detaches the view while the session keeps running.

On a cooperative exit, stop controller updates and timers, dispose the coordinator (request cancellation or await publication), then close the worker. Detach and widget disposal also request idempotent cleanup. The OS may terminate the app without waiting. There is no service that resumes a scan. Startup recovers unfinished runs and reads committed metadata. A worker loss can still require reopening the app.

## Native selection and index state

The Windows runner already has an STA and UTF-16 conversion. A narrow MethodChannel presents one owned [native directory dialog](https://learn.microsoft.com/en-us/windows/win32/api/shobjidl_core/ne-shobjidl_core-_fileopendialogoptions) with filesystem and folder flags, no shortcut dereferencing and no addition to Recent. This uses the existing runner and Windows SDK without a new picker dependency. The selection is only a candidate for `registerWindows`. The production scanner rechecks NTFS eligibility and private storage exclusions. Android uses `pickAndroid` with a new claim, then queries the provider's display name under that claim. Failures, including duplicate selection and display-name lookup, compensate via the same owner. A pending release has an explicit retry action.

The Index controller admits one operation at a time, including the picker and post-publication summary read. Registration immediately starts a scan. Batch discovery precedes the staging acknowledgement, so found and staged counts can differ. Elapsed time is sampled at progress events. There is no inferred total. Cancellation closes at publishing. The controller never converts a late result to cancellation. Failed scans keep counts and timestamps. An unresolved response triggers exact run-ID lookup. If still ambiguous, show unknown state and advise reopening. A successful removal clears the map entry and its search scope. Removal requires explicit confirmation and leaves files untouched.

## Local query state

Text changes invalidate rows and cursors immediately. After 250 ms without edits, the latest intent can run. The controller keeps one active repository call and one replaceable pending intent, even across pagination and retries. Generation and request ID checks suppress stale results and errors. SQL already submitted still completes. A busy response offers retry, including continuation from the same cursor if a later page fails.

Lazy result slivers render loaded pages. Load more appends 50 at a time and holds the requested rows until reset. No total count query runs. Query or filter changes, publication, uncertain publication and removal reset to page one. Pages have independent snapshots. Lookup uses the shared folder map, without per-file database queries or access probes. Results display the last published metadata, including unknown values and known availability warnings. See [ADR 0006](adr/0006-local-filename-search.md).

## Local files and permissions

| Local concept | Responsibility |
| --- | --- |
| Root | Records a user's selected directory and the platform-specific access needed to reopen it. A new root is private by default. |
| File entry | Stores an opaque device-local file ID, root ID, private locator, filename, search fields and available size and modification time. Treat missing optional metadata as unknown. |
| File locator | On Windows, resolve through the selected directory and validate the opened object, including reparse points. On Android, retain the SAF tree grant and provider document reference. Enumerate and open through the provider. |
| Peer grant | Binds a verified peer identity to permitted roots and operations. Enforce it at the device that owns the files, both when answering queries and when opening a file for transfer. |

Paths, content URIs and private locators stay on the owning device. Persist a SAF grant only when the provider and returned flags allow it. Check the grant after restart and when opening the item. A revoked grant disables the root and prompts the owner to select it again. Removing a root withdraws it immediately and removes its index rows. Withdrawing a peer's sharing grant affects that peer's access while preserving the owner's local index. [Android SAF documentation](https://developer.android.com/training/data-storage/shared/documents-files)

## Local index foundation

`DatabaseService.open()` resolves `seekspan.db` through `path_provider` in the OS application-support directory. On Android this is the app's internal files directory. Android backup rules exclude the database and its journal, WAL and shared-memory sidecars from cloud backup and device transfer. On Windows the plugin uses the per-user Roaming AppData folder, which is subject to Windows profile policies. Tests supply an absolute path within a fresh temporary directory. The shell shares this one service across Index and Search.

| Table | Version 1 columns and integrity |
| --- | --- |
| `indexed_roots` | `id` (primary key), `display_name`, `locator`, `platform`, `created_at`, nullable `last_indexed_at`, and `status`. Exact `(platform, locator)` values are unique. Platform is `windows` or `android`. Status is `pending`, `indexed`, or `inaccessible`. |
| `files` | `id` (primary key), `root_id`, `name`, `extension`, `locator`, `indexed_at`, and nullable `relative_path`, `size_bytes`, `modified_at`, and `mime_type`. Size must be nonnegative when present. The enforced root foreign key cascades on metadata deletion. Exact `(root_id, locator)` values are unique. The `(root_id, id)` index supports per-root pagination and cascade lookups. |

Both tables use SQLite strict typing. Timestamps are integer Unix epoch milliseconds and read back as UTC. A missing size or timestamp uses SQL NULL. An empty extension represents a file without an extension. The repository lowercases the supplied final extension and strips its leading dot. SQLite generates opaque IDs independently of locators. An upsert matches the exact root and locator and preserves the existing ID. A filesystem rename may change the locator and produce a new ID. The platform adapters verify the selected object at retrieval time. See [ADR 0012](adr/0012-verified-retrieval.md).

One long-lived isolate owns the database connection and prepared statements. Repositories bind metadata as SQL parameters and exchange results asynchronously with the worker. One request completes before the worker starts the next. The service caps in-flight requests at 64, identifies replies by request ID, fails outstanding work on unexpected termination, and drains accepted requests on close. Root and file lists use a last-ID cursor and return at most 200 rows. Each page reflects the database at the time of its query.

A file batch accepts up to 500 rows for a root. It reuses one bound upsert statement within `BEGIN IMMEDIATE` and rolls back the batch on failure, including changes to previously saved rows. The indexing engine writes scan batches into a per-run staging table. Direct CRUD and file-repository batches still affect published rows immediately and are reserved for explicit metadata operations. See the [SQLite ADR](adr/0002-use-sqlite.md) for schema upgrades, journaling and capability detection.

## Windows scanner foundation

`FileScanner.scan(authorizedRootLocator)` starts one lazy `ScanSession`. Its single-subscription stream sends immutable `ScanBatch` values containing observations, path-free issues and cumulative counts. `summary` completes after cleanup and distinguishes `complete`, `incomplete`, `cancelled` and `rootFailed`. The caller consumes the stream or cancels the session. The contract leaves locator syntax and grant validation to the adapter. The Android adapter uses the same contract for SAF tree and document references and omits unavailable relative paths or metadata.

Each `ScannedFile` holds the original name, lowercase final extension without the dot, private locator, optional relative display path, byte size, UTC Unix epoch milliseconds and a MIME hint. A leading dot alone, a final dot or the absence of dots yields an empty extension. Windows uses `/` between relative display components and an opaque verbatim volume-GUID path for the locator. The MIME table covers common filename suffixes and leaves unknown types null. The adapter reads metadata only. The publication transaction assigns database IDs and persistence timestamps.

Windows accepts a supplied drive-letter path below the root of a directly mapped local NTFS volume. Invalid or ambiguous path components, whole-volume roots, UNC paths, mapped shares, SUBST drives, caller-supplied device paths and other filesystems are outside the MVP adapter's scope. Ordinary hidden files and directories are eligible. All reparse, offline, recall-marked and device entries are excluded. See the [filesystem boundary](THREAT_MODEL.md#windows-scanner-boundary).

The indexing coordinator must construct the adapter with `WindowsFileScanner.forApplication()`. It resolves standard application support using the same `path_provider` API as the default database. It also resolves the application-specific cache. The provider may create these directories during initialization. Supply existing directories for any other Seekspan-private data in `additionalPrivatePaths`, including the parent of any custom database, credential storage and app-managed staging files. Recreate the scanner when that storage layout changes. If the factory cannot resolve standard storage or the worker cannot identify any protected directory, stop the refresh and report the failure. Use `forSyntheticFixture` for disposable test and benchmark storage only. The worker rejects roots under protected directories and skips protected descendants and multiply linked files.

The Windows adapter runs synchronous native metadata operations in a dedicated Dart isolate. An iterative depth-first walk keeps a directory handle and an 8 KiB native enumeration page per active depth. It opens each child relative to its parent handle and confirms type, attributes and file ID before using the opened object. This avoids recursive call stacks, whole-directory buffering and concurrent fan-out. It also keeps enumeration anchored when paths are concurrently modified. The direct `ffi` dependency was already in the lockfile. It provides native allocation and UTF-16 conversion. Windows supplies the system libraries at runtime. [Native open](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/ntifs/nf-ntifs-ntopenfile) · [Directory enumeration record](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/ntifs/ns-ntifs-_file_id_both_dir_information)

Each consumer request permits at most 32 traversal steps and one batch. A paused consumer stops issuing requests. One already requested batch can finish. Explicit cancellation and subscription cancellation stop requests. The worker closes directory and guard handles, frees native buffers and releases its library references before sending the terminal summary. A synchronous call already in progress can delay cancellation. Use the session cancellation API since forcible isolate termination can bypass Dart cleanup. Progress counts eligible observations, opened directories, excluded or failed files and directories, and errors. It can include observations in a batch that was in flight at cancellation.

Work is linear in entries visited plus the total length of emitted paths and the supplied root and exclusion paths. Traversal state is linear in active depth, with one fixed-size native page per level, bounded observation batches and handles for validated root and exclusion ancestry. The number of sibling files or directories does not grow the traversal stack or Dart queue. Consumers own any longer-lived buffering.

Policy exclusions contribute to skip counts. A failed entry open, changed object, disappearance after enumeration or unreadable subtree contributes a structured issue and makes the scan incomplete. A failure opening or starting enumeration of the root is a root failure. A completed traversal is an observation of a changing tree and may miss changes made after a name was visited. Until the scanner can supply per-subtree coverage, an incomplete scan cannot authorize removal from the previous index anywhere in that root.

## Android SAF scanner

`AndroidStorageAccess` and `AndroidFileScanner` share one versioned MethodChannel. MainActivity uses FlutterFragmentActivity to supply the AndroidX activity result registry and registers an engine-scoped Kotlin handler. An engine-specific picker key survives activity reattachment to that engine. A full activity detach fails a pending picker. Process death loses the in-flight request. A fresh engine requires a fresh picker request and can reopen grants committed earlier.

The picker requests a read, persistable tree grant with the local-only hint. The optional initial directory only positions the picker. Check the returned read flag, validate the exact tree shape and installed provider, then inspect the OS persisted grants. A temporary-only result without an existing persisted read fails. After taking the read bit, check the OS grant again. Selection cancellation returns null. A missing grant, rejected provider, persistence failure and picker conflict have separate path-free error codes.

The system ExternalStorageProvider at `com.android.externalstorage.documents` is the allowlisted provider. Validate its exact package and system-app flag through a targeted manifest visibility declaration. Its eligible local shared volumes include primary shared storage and mounted local volumes exposed by that provider under the same policy. Only primary shared storage has device evidence. OEM alternatives, cloud providers, DownloadsProvider and MediaDocumentsProvider are outside this adapter. The provider, not the scanner, interprets opaque volume and document identifiers. [AOSP ExternalStorageProvider](https://android.googlesource.com/platform/frameworks/base/+/840c617c3869222132748fb54f4126f19605de0e/packages/ExternalStorageProvider/src/com/android/externalstorage/ExternalStorageProvider.java)

The caller supplies a stable owner key per independent root registration (1–128 ASCII letters, digits, dots, hyphens or underscores). Re-selecting for the same owner and exact URI is idempotent. Independent owners can share a grant. Release removes that owner's claim and only drops a known managed grant after the last claim and active lease disappear. A busy release can be retried after scan cleanup. Untracked pre-existing grants remain held. Check persisted read and validate the root document independently on every scan. An OS grant may outlive a deleted directory.

### Android permission recovery

The original picker took the Android read before writing the ownership ledger. The Dart caller then inserted the root and treated every error as proof of failure. A lost reply after commit could release a valid grant. Removal used the reverse order and could strand a registered folder without its grant. Android, private preferences and SQLite have independent commit points.

The coordinator already serializes picker, registration, removal and refresh per database. A single pending operation in the existing private `saf_owners` preferences therefore suffices. The operation records add or remove, the exact canonical tree, the random index owner, a digest of the database path and a nonce. A SHA-256 token binds these values and the sorted claim set, including the pre-existing marker. The token detects stale replies and inconsistent records. The native worker commits the new owner and operation together before taking a grant. No additional preferences file, SQL migration or persistent tree catalog is needed.

After SQLite initialization, exclusive locking, run recovery and a successful summary load, `AppServices` reconciles before exposing the controllers. Each registered root is independently checked for its native owner and actual Android persisted read. A failed check marks it unavailable in memory. The historical publication stays searchable. Startup and retry do no tree enumeration or grant acquisition. The picker remains explicit.

Under the coordinator slot, read at most one intent. One worker query looks for the owner anywhere or the exact Android tree, with a second row sufficient to detect conflict. A matching pair keeps the claim. A different or legacy owner on the same tree protects the grant while the pending claim is retired. With no matching row, retire only the intent’s claim. Multiple matches, mismatched trees, unreadable state or a changed token prevent destructive cleanup. The native worker revalidates the operation under the same process lock as leases, refuses active use, checks actual persisted read, and drops only the last known managed read. After confirming absence it commits the ledger change and intent deletion together. Shared or pre-existing grants skip the OS release. A retry repeats the lookup, including after lost replies. Database identity assumes one private catalog per stable path.

| Interruption or failure | Durable result and recovery |
| --- | --- |
| Before launch, picker cancelled, or result lost before the worker starts | No persistent change. An in-process picker gate rejects overlap. Configuration reattachment reuses the activity result key. Permanent detach errors pending calls. A fresh engine cannot consume the old picker result. |
| Native intent write fails, or process stops before taking read | No new read is requested on a failed commit. A saved provisional claim can be retired without an OS drop if no read exists. A failed preferences commit can affect the in-memory cache. A new synchronous write must succeed before trusting it again. |
| After taking read, before verification, display-name lookup, SQLite insert or legacy bind | The pending owner already exists. With no committed registration, compensate that owner. Duplicate picks protect the existing root. An engine detach can leave a worker action to finish, covered by the same intent. |
| After SQLite insert or bind, before acknowledgement or scanning | Look up the exact pair even after a write exception. Keep the registration. A folder without a first publication can be indexed manually. After acknowledgement there is no remaining intent. |
| Before removal intent or before the metadata delete commits | The root still exists. Preserve its grant. An aborted transaction leaves the publication intact. Recovery never retries the deletion itself. |
| After the confirmed metadata delete commits, before release or its response | Invalidate scoped search on confirmation. An absent root permits the previously recorded cleanup. A lost delete reply requires a durable reread. |
| Lease, provider error, interrupted OS release, failed final preferences commit or a second crash during recovery | Keep the operation retryable. If the read is already absent, finish the ledger without a second drop. If the final write committed, the next check sees no operation. |
| Initialization fails, ownership is inconsistent or an outcome cannot be read | Skip release. Retry opening the intact database or use **Retry check**. Pending reconciliation pauses folder mutations. Search uses the last published rows. Persistent corruption may require separate repair. |

The design assumes one Android application process and cooperating grant users. Native control runs on the existing bounded worker. Each touched tree allows up to 1,024 claim entries. A path mismatch fails closed. Legacy claims without an intent, unknown OS grants and lost registry data lack evidence for automatic cleanup. No scan or registration is inferred from them. An external revocation can occur after any check. See [ADR 0005](adr/0005-transactional-index-publication.md) and the [device evidence](TESTING.md#android-permission-recovery).

### In-process channel protocol

| Method on `com.seekspan.seekspan/saf.v1` | Request and reply |
| --- | --- |
| `pick` | Owner and optional initialTree. The index supplies its database path to journal acquisition. Returns the canonical tree after persistence, null on cancellation or a path-free error. |
| `prepareRemoval`, `pending`, `settle` | Record the removal before SQLite deletion, read the scoped intent, then apply keep, shared or release against its exact token. Only the coordinator supplies a decision. |
| `folderName` | Tree and owner. Reads only the provider display name after checking persisted ownership on the bounded worker. |
| `hasRead`, `release` | Exact tree, plus owner for release. Replies are a persisted-read boolean or released / retained / absent. |
| `start` | Tree. Returns a native UUID. One active session per engine. A competing start fails busy. Validation and provider I/O start on the first pull. |
| `next` | Session ID. Returns files, issues, cumulative progress, nullable status and nullable terminal issue. One outstanding pull. A terminal page closes the session before delivery. |
| `cancel` | Session ID. Signals an active query on a separate executor and acknowledges after serialized cleanup. Cancellation after the terminal page is idempotent. |

Each file map carries name, URI, display path, size, modified time and MIME. Each issue is an operation/kind pair. Progress holds discovered files, visited directories, skipped files, skipped directories and errors in that order. Dart validates page size, counts, statuses and document URI membership in the exact tree envelope. Dart constructs immutable batches and uses the shared final-extension function. An explicit cancel also works before listening and while paused. A pause permits one outstanding response. Subscription cancellation uses the same shutdown path. Exactly one Dart summary settles independently of a paused listener; explicit cancellation reports the last decoded progress.

### Traversal and coverage

One bounded worker executor owns the root check, cursor stack and grant operations. A second bounded executor can signal a blocked provider. A depth-first iterative walk queries document ID, name, MIME, size, modification time and flags together. It constructs root, child and document URIs with DocumentsContract builders. Each pull advances up to 32 row/EOF steps, opening a child cursor when needed. There is no per-file metadata query, pagination requirement, sort requirement or content access.

The directory MIME identifies folders. Virtual and partial documents are policy skips. Missing identity, name, flags or MIME prevent reliable classification and produce an issue. Preserve duplicate display names; a repeated document ID, including a cycle, is an issue. Return the original name, provider MIME and optional display path. Unsafe components (separators, controls or dot navigation), unsafe ancestors and overlong display paths yield null paths. Keep zero-byte size. Missing size or time is null. This provider's zero modification time means unknown. Positive times are Unix epoch milliseconds. The scanner assigns no database IDs.

Expected traversal work is linear in visited rows plus processed identifier and display-path lengths, excluding provider costs. Client state includes one cursor and bounded display prefix per active level, one batch and a hash set of all visited identifiers. Depth is capped at 32 frames including the root. The set is capped at 100,000 identifiers and two million UTF-16 units. Exceeding a cap ends coverage with an issue. Provider-side materialization and Android cursor windows have their own memory costs; the adapter cannot bound provider internals.

Null, loading and error cursors are failures. Root validation or an initial root enumeration failure gives rootFailed. Malformed entries and failed subdirectories produce issues and allow accessible siblings to continue. Permission loss or inability to continue after observing root rows ends incomplete. Recheck the persisted grant between pulls and at completion. Explicit cancellation signals the query and releases cursors and the lease when the provider returns. Engine detach rejects pending calls and schedules the same signal and worker cleanup. A provider that ignores cancellation can delay cleanup. Use only complete coverage to propose removals from a prior index.

## Transactional indexing

```mermaid
flowchart LR
    User[Explicit local selection] --> Auth[Platform authorization]
    Auth --> Run[Create active run]
    Run --> Scan[FileScanner session]
    Scan -->|One bounded batch| Stage[(staged_files)]
    Stage -->|Acknowledgement| Scan
    Scan -->|Complete summary| Check[Revalidate access]
    Check --> Publish[One SQLite transaction]
    Stage --> Publish
    Publish --> Files[(files and indexed_roots)]
    Publish --> Outcome[(Durable success and counts)]
    Scan -->|Failure or cancellation| Discard[End run and delete staging]
```

Open the database and construct `IndexingCoordinator.forApplication(database)`. Call `registerWindows` with a user-selected directory or invoke `pickAndroid` from a user gesture. Pass the returned root ID to `refresh`. Each session exposes its latest progress, a cancellation method and one terminal result. A synchronous progress listener can observe staging without accumulating a stream backlog. Remove a registration through `remove`. The owner disposes the coordinator before closing the shared database.

One database worker holds SQLite's exclusive connection lock for its lifetime. Recovery runs after migration and before readiness. The scanner and database each do blocking work off the UI isolate. A coordinator holds no database transaction while traversing the tree, checking permissions or waiting for the consumer. Read [ADR 0005](adr/0005-transactional-index-publication.md) for the SQL boundaries, failure semantics, authorization and disk trade-offs.

## Peer foundation

The shell owns a lazy `DeviceIdentityService` through `AppServices`. Devices requests the public view on **Show fingerprint** or initializes the identity when explicitly enabling local networking. Startup and index recovery never wait on identity storage. Closing the app rejects new identity initialization and waits for one already in progress. The Windows store lives under the same excluded per-app LocalAppData directory resolved by the scanner. The Android adapter uses internal no-backup storage. The credential stores never write key material to SQLite. A surviving public certificate or trust record prevents fresh key creation even if OS storage looks pristine. See [ADR 0007](adr/0007-peer-identity-and-diagnostics.md) for the record, concurrent writers and recovery.

The separate lab entry point composes synthetic diagnostics. It runs in debug mode with separate credentials. Each process publishes a fresh public test certificate to its private operator interface. A local operator supplies the selected interface address, other endpoint and expected DER from the other device. A process-specific command ID prevents replaying stale control files. Access to the local account and authorized USB debugging is trusted.

- `DiscoveryService` starts and stops explicitly. `MdnsLink` owns a link-scoped IPv4 multicast socket and, on Android, one Wi-Fi multicast lock. Observations expire in memory and never trigger a connection. A restart discards observations and changes the label.
- `DiagnosticTransport` binds TCP only on the selected address, filters the one provisioned source address, limits admission before TLS and verifies both certificates. An explicit ping opens a fresh connection. Discovery failure leaves the manually provisioned endpoint usable. The protocol has no database, search or file dependency.
- Stop discovery before closing the listener, cancel pending attempts and close accepted sockets. Stop on engine detach and expire the debug session after five minutes of foreground operation. The OS can terminate a process without running cleanup. Remote leases bound stale presence.

See the [implemented wire profile](PROTOCOL.md#implemented-diagnostic-profile), [threat boundaries](THREAT_MODEL.md#diagnostic-boundary) and [physical evidence](TESTING.md#peer-foundation). The production flows below use separate credentials.

## Distributed search

```mermaid
sequenceDiagram
    actor User
    participant A as Origin
    participant L as Local index
    participant B as Authorized peer
    participant C as Another authorized peer
    User->>A: Select All available devices and enter a filename
    par Local lookup
        A->>L: Query published history
        L-->>A: Local matches
    and Peer B
        A->>B: Authenticated search
        B->>B: Filter by current grants and query own index
        B-->>A: Bounded match metadata
    and Peer C
        A->>C: Authenticated search
        Note over A,C: Deadline expires without a response
    end
    A-->>User: Show available results and peer C timeout
```

Use the same filename and extension semantics for local and remote search. Parameterize database queries and treat the filename text as literal input. The local repository uses a schema-v3 B-tree on the folded filename, stable file ID and filter fields. A range seek covers exact and prefix matches, and a literal index scan supplies general substrings. The worker returns bounded pages of published metadata. See the [query contract, continuation rules and FTS5 evaluation](adr/0006-local-filename-search.md). Apply each peer's scope before limiting results. [SQLite decision](adr/0002-use-sqlite.md)

Query authorized online peers concurrently within a bounded fan-out and deadline. Associate each response with the current query and authenticated device, then merge on `(deviceId, fileId)`. Identical filenames on different devices remain distinct. Ignore late responses after cancellation or a new query. Remote results are transient. An unreachable peer's status stays visible alongside matches from devices that answered.

### Production coordination

AppServices attaches a FederatedSearchCoordinator to the existing application-scoped FilenameSearchController and supplies a RemoteSearchHandler to DevicesController. The screen receives display rows with separate local and remote types. This device keeps the original 50-row local pagination. All available devices adds at most two concurrent peer calls, independent of local completion. Single-device mode omits the local lookup. The local folder filter disappears in remote scopes. Changing the query invalidates every old callback immediately. Peer pages stay in memory and have source-specific status and continuation state.

DevicesController reuses the selected interface, current pin objects, discovery observations and successful manual Check hints. The trust list supplies labels. No stable ID goes into discovery. Every page uses a new bounded TLS exchange. At the owner the handler runs the scoped repository against the same exclusive worker as Index. It projects a narrow frame, rechecks authorization and submits synchronously. Read the [decision and limits](adr/0011-live-federated-search.md) and [v1 grammar](PROTOCOL.md#search).

## Device pairing

The production shell owns one `DevicesController` through `AppServices`. It loads the bounded trusted list through the same exclusive database worker as Index and Search. A corrupt trust record disables networking and preserves local search. The credential service remains lazy. Startup performs no LAN activity. Network resources live across navigation. Hiding, detaching, explicit disablement, exit, loss of the selected interface or invalid local validity stops the session. Restart always starts offline. The interface poll cannot detect a different LAN that retains the same address and interface index.

[QR pairing](adr/0009-qr-pairing.md) is the recommended entry on Windows and Android. The controller owns one QR session alongside the manual exchange. QrPairing wraps the existing admission policy. QrExchange only handles public cards. QrInvitation validates bounded optical data and creates or verifies a proof over both cards and the invitation. A provisional admission is short-lived and claim-only. Successful consumption hands the original deadline and both public offers to PairingPolicy. No database or credential code depends on the onboarding method. The Android view owns CameraX and a single ZXing worker. PairingCode paints a local matrix. Neither adapter decides trust.

In the manual flow the user selects a local private address, then chooses an untrusted discovery hint or types a remote address. `PublicExchange` sends only the public offer while explicitly open. `PairingPolicy` holds the verification and approval state, the current admission objects and the bounded receipt check. `PeerTransport` uses the shared TLS implementation and strict decoder. Production search consumes verified inbound evidence. Retrieval checks a new authenticated connection before disclosing content. Only the local user can edit grants. See [production protocol](PROTOCOL.md#production-pairing-v1) and [ADR 0008](adr/0008-production-pairing.md).

```mermaid
sequenceDiagram
    actor Owner
    participant A as Origin
    participant B as Responder
    Owner->>A: Select peer and exchange public identities
    Owner->>B: Select peer and exchange public identities
    A-->>B: Public bundle and random A attempt
    B-->>A: Public bundle and random B attempt
    Owner->>A: Compare B's full fingerprint and approve
    Owner->>B: Compare A's full fingerprint and approve
    A->>B: Fresh pinned mTLS, confirm both IDs and attempts
    B->>B: Commit locally once
    B-->>A: Authenticated, correlated receipt
    A->>A: Recheck live attempt and commit locally
    A->>B: Fresh trusted mTLS ping
    B-->>A: Authorized pong
```

### Schema v4

One migration adds two strict tables without modifying the v3 publication and search tables. `local_certificate` is a singleton containing the validated public leaf bundle. `peer_trust` has the remote device ID as its primary key, the unique validated bundle (including SPKI, DER leaf, protocol and both fingerprints), local device ID, unique local and corresponding remote attempt IDs, UTC pairing time and nullable UTC revocation time in milliseconds. The attempt IDs are correlation values with no bearer authority. The conditional upsert permits a fresh pairing over a tombstone and refuses to overwrite a live row. There is one row per ever-paired key, no history of abandoned sessions. Addresses, display names, last-seen observations and private keys are absent. A successful authorized ping gives a 15-second recent-authentication indicator in memory. A trusted row alone never indicates reachability.

`PeerRegistry` owns these writes. The UI requests high-level actions. A live row is usable only for the matching local identity and valid peer profile. The process immediately blocks on revocation and retries a failed durable withdrawal. An application restart reads committed state. The worker retains its existing version checks and migration transaction. Both tables inherit the existing Android backup exclusions and Windows private-directory protection. Windows profile policy and local disk confidentiality remain important.

### Schema v5 and folder permissions

`AppServices.sharing` connects one `SharingService` to the existing pairing policy, lifecycle, indexing coordinator and SQLite worker. It closes admission before shutdown and drains accepted work. The editor lists registered folders eight at a time and never displays their locators. An available label records a local check at load time. A trusted peer may have zero grants. A saved grant may be ineffective.

Schema v5 introduces `peer_root_grants` and the singleton `sharing_state` revision. The key is `(device_id, root_id)`. Rows always permit metadata search subject to live checks. Retrieval is an additional bit. Deleting the row withdraws both. A root cascade, SAF owner replacement or trust transition clears affected rows. The trust tombstone and grant cleanup commit together. Re-pairing starts private.

The [authorization decision](adr/0010-peer-root-sharing.md) covers current TLS admission, storage, revision, scheduling and publication. The Windows probe uses the same private paths and native opens as refresh. The Android probe checks unique ownership and current read, validates the root with a disposable leased scanner session and closes it without enumerating children. The service suspends checks while Index owns the coordinator slot. This avoids races with registration, removal, reconciliation and refresh.

`LocalSearchRepository.search` remains the historical owner view. `RemoteSearchHandler` uses `searchScopedPage`, which requires a live allowed scope and filters both ordered SQL streams before limits, then revalidates the result. Final admission runs after encoding. See [integration rules](PROTOCOL.md#local-authorization-boundary).

## File transfer

```mermaid
sequenceDiagram
    actor User
    participant R as Receiving device
    participant S as Source device
    participant D as Receiver storage
    User->>R: Select remote result and request download
    R->>S: Request file by opaque ID over authenticated session
    S->>S: Recheck peer grant, root and source handle
    S-->>R: Correlated header with exact length
    loop Until end of stream
        S-->>R: Send next chunk and update source hash
        R->>D: Stage bytes while counting and hashing
        R-->>User: Report bytes received
    end
    S-->>R: Final SHA-256 digest over the streamed bytes
    R->>R: Check framing, digest and size
    alt Verified and destination write succeeds
        R->>D: Publish verified file
        R-->>User: Transfer complete
    else Cancelled, failed or disconnected
        R->>S: Stop stream if connected
        R->>D: Clean up partial output
        R-->>User: Report outcome and any cleanup needed
    end
```

### Schema v6 and storage adapters

[ADR 0012](adr/0012-verified-retrieval.md) describes migration and platform guarantees. The shared database worker atomically migrates staging and published rows with nullable NTFS evidence. The existing key, revision triggers and planner hint remain. RemoteSearchHandler issues bounded references after response admission. AppServices connects DevicesController and SharingService to one TransferCoordinator, the same worker and the scanner's exclusion set. The coordinator tracks both directions and up to 20 in-memory sessions. A transport-created identity and a fresh retrieval-specific decision are mandatory. Index and sharing changes fence active sends. No destination locator is remote.

Windows selects a folder before requesting bytes. A dedicated isolate holds the anchored handles and hashes each bounded read or write. Android uses pull-based MethodChannel calls to a bounded Kotlin worker, hashes there and waits until the private copy verifies before asking for a destination folder. The picker can stop networking. The local save no longer needs the connection. Windows commits by non-replacing rename. SAF creates a new document and verifies its saved bytes, with no atomicity guarantee. Closing the app drains transfers before releasing the database. See [wire bounds](PROTOCOL.md#file-retrieval).

### Transfer admission and cleanup

An outgoing transfer can wait up to 250 ms total for competing authorizations or folder listings during each revalidation. Check both slots again on each wake without restarting the timer. New requests retain the existing busy response. Waiting confers no privilege. The session rechecks the original generation, epoch and transport before requesting an independent live decision. If the slot stays busy or a check fails, stop sending.

After open, the sender repeats full authorization before completion and at the first chunk boundary after one second. Two seconds is the maximum full-probe age at submission. Android also calls checkRead on the active source session. The Kotlin worker checks its lease, cancellation, exact persisted tree read and owner claim. It avoids a new provider query for every chunk. Each sample permits at most four 64 KiB chunks and expires after 250 ms measured from submission. A short write can require a fresh probe before resuming. Charge the entire chunk to the newest sample. Recheck the live synchronous policy in the write turn.

Native close errors can leave cleanup unconfirmed independently of a successful save. Windows reports failures to rearm deletion or close guarded handles through an isolate marker. Android drains accepted work before executor termination and releases any remaining descriptors. A lost commit reply remains ambiguous. No startup sweep is permitted.
