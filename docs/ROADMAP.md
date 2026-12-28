# Roadmap

Seekspan supports local indexing, opt-in federated filename search and verified single-file downloads on Windows and Android. These versions describe the intended order of work. Dates, dependencies and platform support beyond Windows and Android remain open.

| Version | Intended outcome | Evidence to review |
| --- | --- | --- |
| v0.1.0 | Core MVP with a per-device local index, secure cross-device search and verified transfers on a reachable LAN. | Run the [MVP acceptance scenarios](MVP.md) on Windows and Android and measure the targets in the [testing guide](TESTING.md). |
| v0.2.0 | Incremental indexing, filesystem monitoring, fuzzy filename search and advanced metadata filters. | Compare a changed tree to a full rescan and document watcher and provider limitations on each platform. |
| v0.3.0 | Distributed metadata synchronization and search for files on offline devices. | Review metadata retention and revocation rules. Demonstrate how results communicate their age and the availability of the source file. |
| v0.4.0 | General document indexing. Optional English image OCR is implemented ahead of this milestone on the feature branch. | Validate supported formats, parser isolation, opt-in content access and index size on a representative corpus. |
| v0.5.0 | Local AI embeddings, hybrid retrieval and semantic search. | Evaluate retrieval quality against a filename and full-text baseline. Measure local compute, storage and privacy impact. |
| v0.6.0 | Secure remote connectivity across different networks. | Review routing, reachability, trust boundaries and any operating costs before choosing a transport. |
| v0.7.0 | Additional desktop platforms and background availability. | Verify storage authorization and OS lifecycle behavior on each proposed platform. |
| v1.0.0 | Stable production release and application store distribution. | Review compatibility, security, upgrades, recovery and the store signing and distribution procedures. |

## Suggested v0.1.0 delivery order

1. **Local index and search.** Maintain the Windows and Android workflows from explicit selection through SQLite publication and local search. Verify retention after access loss and clean up interrupted registrations.
2. **Peer trust and grants.** [Secure pairing and persistent trust](adr/0008-production-pairing.md), [Windows-Android QR pairing](adr/0009-qr-pairing.md) and the local security review and fixes are complete. The operator paired both release apps using the OnePlus camera. Track [remaining physical checks](TESTING.md#qr-pairing), key custody and Android target 37 consent separately. [Directional folder permissions](adr/0010-peer-root-sharing.md), offline withdrawal and internal scope enforcement are implemented. See [validation](TESTING.md#folder-sharing). Pairing alone grants no access to data.
3. **Federated queries.** Implemented [live federated search](adr/0011-live-federated-search.md). Review [timing and device evidence](TESTING.md#live-federated-search), repeat slow-link and address-change tests, and investigate latency tails before committing to a service target.
4. **Verified retrieval.** [Single-file pull](adr/0012-verified-retrieval.md) is implemented. Complete the remaining [physical and failure checks](TESTING.md#verified-retrieval), review SAF limitations and repeat performance measurements before release.
5. **Release evidence.** Complete the two-device acceptance run, benchmark the targets and record limitations against the corresponding build.

The local slice is implemented on Windows and Android. Only complete scans publish changes. See [local acceptance evidence](TESTING.md#production-local-ui). [Android grant recovery](ARCHITECTURE.md#android-permission-recovery) now reconciles interrupted registration and removal. Keep local SAF ownership independent of remote sharing grants.

## Image text evaluation

The [image OCR extension](ARCHITECTURE.md#offline-image-text) is outside the frozen MVP. Verify [native and peer acceptance](TESTING.md#image-text) before promotion. Future work includes compressed TIFF and HEIF evaluation, additional pinned language packs and stronger decoder isolation.

## Preparation gate

Keep v0.1.0 scope frozen. Use the [release review](RELEASE_READINESS.md) to close outstanding acceptance evidence, hosted checks, notices, privacy text, support boundaries, packaging and signing. The [audit register](SECURITY_AUDIT.md) distinguishes corrected behavior from unverified cases. Historical milestone signoffs describe their original builds.
