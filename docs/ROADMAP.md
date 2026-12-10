# Roadmap

Seekspan is at the Flutter starter stage. These versions describe the intended order of work. Dates, dependencies and platform support beyond Windows and Android remain open.

| Version | Intended outcome | Evidence to review |
| --- | --- | --- |
| v0.1.0 | Core MVP with a per-device local index, secure cross-device search and verified transfers on a reachable LAN. | Run the [MVP acceptance scenarios](MVP.md) on Windows and Android and measure the targets in the [testing guide](TESTING.md). |
| v0.2.0 | Incremental indexing, filesystem monitoring, fuzzy filename search and advanced metadata filters. | Compare a changed tree to a full rescan and document watcher and provider limitations on each platform. |
| v0.3.0 | Distributed metadata synchronization and search for files on offline devices. | Review metadata retention and revocation rules. Demonstrate how results communicate their age and the availability of the source file. |
| v0.4.0 | Local full-text document indexing and OCR. | Validate supported formats, parser isolation, opt-in content access and index size on a representative corpus. |
| v0.5.0 | Local AI embeddings, hybrid retrieval and semantic search. | Evaluate retrieval quality against a filename and full-text baseline. Measure local compute, storage and privacy impact. |
| v0.6.0 | Secure remote connectivity across different networks. | Review routing, reachability, trust boundaries and any operating costs before choosing a transport. |
| v0.7.0 | Additional desktop platforms and background availability. | Verify storage authorization and OS lifecycle behavior on each proposed platform. |
| v1.0.0 | Stable production release and application store distribution. | Review compatibility, security, upgrades, recovery and the store signing and distribution procedures. |

## Suggested v0.1.0 delivery order

1. **Local index and search.** Start with a Windows slice from user-selected root through recursive scan, SQLite persistence, manual refresh and a filename or extension lookup. Keep storage locators behind a shared interface. Exercise it early with an Android SAF document tree, including permission loss.
2. **Peer trust.** Prove identity provisioning, verification, trust persistence and revocation on two physical devices. Add LAN discovery and manual connection using the same verification path.
3. **Federated queries.** Search each authorized index under the peer's grants. Combine results with source attribution, deadlines and partial failure reporting.
4. **Verified retrieval.** Pull a file in each direction, stream to a user-selected destination, verify the digest and exercise cancellation, access withdrawal and destination errors.
5. **Release evidence.** Complete the two-device acceptance run, benchmark the targets and record limitations against the corresponding build.

For the first implementation milestone, a user should be able to select a Windows fixture tree, find a nested file, restart the app and repeat the search from the persisted index. An aborted refresh should identify the affected root and discard the unfinished scan. A finished scan with unreadable entries should report the gaps and keep accessible siblings searchable.
