# v0.1.0 scope and acceptance

Seekspan's first product release should let a person find a file on either of two running devices and retrieve a verified copy over their LAN. The application now implements local indexing and live federated search on Windows and Android. Select a folder in My folders to authorize and scan it, refresh or cancel manually, search published filenames with folder and extension filters, and reopen without a rescan. Incomplete refreshes retain the entire previous publication. Confirming removal deletes local metadata and leaves files intact. Results describe past observations. Devices supports opt-in local discovery, manual fallback, full-fingerprint pairing, persistent trust, authenticated connection checks and offline revocation. **Pairing shares nothing from the index.** Offline per-peer folder settings and internal authorization are implemented. Use the [live search workflow](../README.md#search-across-devices) for authorized metadata. [Verified retrieval](../README.md#download-a-verified-copy) is implemented for single files with known lengths. The [production workflow](../README.md#pair-two-devices) needs no developer provisioning. See the [local workflow](../README.md#search-a-local-folder) and [production validation](TESTING.md#production-local-ui).

## Two-device acceptance run

Use one Windows x64 machine and one Android 16 ARM64 device on the same reachable LAN. Keep both apps open. Create synthetic files with known names, extensions and contents. On each device create a nested directory to index and a neighboring directory to leave unselected. Include two distinct files with the same name, one on each device.

| Capability | What a tester should observe |
| --- | --- |
| Choose a root | The Windows picker accepts a user-selected directory. The Android Storage Access Framework (SAF) picker grants access to a document tree. Canceling either picker leaves existing selections intact. |
| Scan and persist | Each device recursively indexes accessible files in its chosen tree into its local SQLite database. Nested files are searchable after reopening the app. The neighboring directory contributes no entries. Android can enumerate and open documents through the provider's content URIs. |
| Search locally | A filename query finds a known nested file. An extension filter narrows the results. A query with no match returns an empty result. With the network disconnected, the same local queries still work. |
| Refresh manually | Create, rename and remove sample files, then trigger a refresh. A finished scan publishes verified changes for the root together. If part of the tree is unreadable, report incomplete coverage and preserve the whole previous publication. Canceling or aborting discards staged observations. The local owner can search retained observations. Peer disclosure checks current access. File retrieval repeats authorization and checks the open object. |
| Discover on the LAN | Each device can find the other through mDNS/DNS-SD. Where multicast is unavailable, entering the reachable peer's address opens the same identity verification flow. Discovery alone gives no access to search or retrieval. |
| Pair and verify connectivity | Start offline. Exercise Windows QR to Android camera and the manual exchange separately. Check refresh, cancellation and expiry before approval. Verify both fingerprints, approve on both screens and confirm on one. Check both ping directions after restart and address changes. Revoke offline, verify denial after restart and require a new exchange. See [QR validation](TESTING.md#qr-pairing) and [manual validation](TESTING.md#production-pairing). |
| Configure sharing locally | After pairing, verify every folder starts private. Configure search only on one folder and separately confirm retrieval on another. Reopen, withdraw offline, test lost local access, remove a folder and re-pair. Verify [internal decisions](TESTING.md#folder-sharing) without sending any names or contents. |
| Enforce remote access | Serve only current eligible registrations. A peer without a grant must learn no file metadata. |
| Search both devices | Explicitly select All available devices. One query searches locally and fans out to trusted peers. Each owner checks authorization independently. Results identify their source device. Both same-named files remain distinct by `(deviceId, fileId)`. A peer timeout leaves successful results visible with an indication of incomplete coverage. |
| Retrieve in either direction | On Windows, explicitly request a file from Android and select a destination. Repeat with the roles reversed. The source authorizes each request. A completed copy has the source bytes' SHA-256 digest. Searching alone never copies a file. |
| Track and cancel | Watch transferred bytes advance, and confirm unknown sizes remain search-only. Cancel a large transfer midway. The receiving app reports cancellation, releases resources and prevents an incomplete copy from appearing as a successful transfer. A later attempt starts from the beginning. |
| Recover from failure | Exercise a removed file, a lost SAF grant, a disconnected peer and an interrupted or corrupt transfer. The user sees which operation failed and can retry after restoring access or connectivity. Existing destination files survive failed attempts. |
| Withdraw access | Remove a peer's share grant and verify subsequent searches and retrievals respect it while local search still works. Revoke the device pairing during an active transfer. The transfer stops and the old identity loses access until a new verified pairing and grant. Removing the local root disables all access through that root and purges its index rows. |

Use generated fixtures and separate app identities to exercise both allowed and denied requests. Test the full workflow on an isolated LAN with internet access disconnected. Detailed benchmark procedures and test layers are in [Testing](TESTING.md). Message semantics and proposed limits are in [Protocol](PROTOCOL.md).

## Outside v0.1.0

An opt-in [image OCR extension](ARCHITECTURE.md#offline-image-text) now exists on the feature branch. It is separate from the original MVP release scope.

- **Search and indexing** — AI or LLM integration, semantic search, vector databases, OCR and document content extraction.
- **Peer availability** — offline peer metadata synchronization, persistent background availability, remote internet connectivity, NAT traversal and relays.
- **Transfer and infrastructure** — resumable transfers, centralized backend infrastructure and cloud-based user authentication.
- **Platforms** — Linux, macOS and iOS.

Later milestones are outlined in the [Roadmap](ROADMAP.md).

## Release evidence

Use the [acceptance checklist](RELEASE_READINESS.md#manual-acceptance) with separate data and identities. Old Windows names remain searchable until refresh and afterward. An older row without NTFS evidence must have no retrieval offer until a complete scan. Confirm the folder ID, index time and permission in the editor. Exercise loss of Android read access separately from local sharing withdrawal. Measure application admission and verify retries without assuming that bytes in flight can be recalled.
