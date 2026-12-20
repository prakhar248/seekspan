# ADR 0010 — Directional folder permissions

**Status** — Implemented for local configuration and internal authorization. [ADR 0008](0008-production-pairing.md) and [ADR 0009](0009-qr-pairing.md) still define the only production connection operations. The [proposed data protocol](../PROTOCOL.md#proposed-data-protocol) has no handlers.

## What the owner grants

Each device decides what another installation may do with one of its local registrations. Neither pairing nor a picker choice expresses consent to disclose anything. A grant on the laptop has no effect on the phone's policy. The Devices editor is local, works offline and confirms increases. Its short device label is derived from the key because the registry deliberately discards onboarding labels. Compare the full key. The folder ID prefix can be matched in Index when names coincide.

| Stored choice | Future filename metadata | Future file contents |
| --- | --- | --- |
| No row | Denied | Denied |
| Search | Eligible for a live check | Denied |
| Search and retrieval | Eligible for a live check | Eligible for a separate live check |

The MVP has no independent use for retrieval by an undiscoverable identifier. Requiring both capabilities makes turning off search a complete withdrawal for that registration. This avoids leaving a known file ID usable. A root decision alone can never authorize the bytes of any particular object.

## Database and withdrawal

The existing exclusive worker migrates v4 to v5 in the existing transaction. Both new tables start without any peer authorization. The grant table is empty and the singleton revision starts at zero. No publication, file ID, index, run, pin or tombstone is rewritten. A conflict aborts the migration. Preserve the database for recovery.

- `peer_root_grants` has a composite text key over the device fingerprint and registration ID. Foreign keys reference both parent records. Indexing the root side also bounds cascade lookup. Strict constraints require search to be 1, retrieval to be 0 or 1 and modification time to be no earlier than creation. Timestamps are UTC epoch milliseconds. No locators or credentials are copied.
- A conditional upsert or delete binds the exact live relationship, including both pairing attempts and public bundle, and the editor's revision. The write and trigger effects share a [SQLite transaction](https://sqlite.org/lang_transaction.html). No read followed by an unconditional write. The service reads back intent after success or failure. A lost acknowledgement never causes a replay. If the state cannot be confirmed, review it and retry locally. A failed or interrupted withdrawal can leave the previous grant in force. Only commit makes withdrawal durable.
- A tombstone leaves the parent row in place. A [foreign key cascade](https://sqlite.org/foreignkeys.html#fk_actions) alone would therefore leave grants behind. A trigger on trust transitions deletes them and aborts if any survive. Fresh approval over a tombstone clears grants again. A stale editor cannot cross that boundary even for the same key. A receipt only repeats an acknowledgement. It never writes grants.
- Removing the root cascades to grants. Re-registration gets a new random ID. A platform, locator or SAF owner change also clears grants, including a legacy rebind. Losing local access alone suspends eligibility. A stored choice can apply again if access to that same registration returns. An explicit withdrawal deletes the choice.

## Live operation boundary

1. The trusted inbound TLS transport alone constructs `AuthenticatedPeer` with its live connection and exact admitted pin. A lookup of a trusted key cannot create this evidence. Pending, QR claim, cancelled, expired and replaced admissions cannot use it. The integration fixture inspects a verified inbound ping in process. Production ping needs no folder check and its response carries no data from the fixture.
2. `SharingService.authorize` checks the current policy object, network state, both validity windows, database health and coordinator state. It reads only this relationship's grants, intersects an optional root restriction and requires a specific root for retrieval. Invalid or empty scope denies. Detailed reasons stay local. A future caller may learn only `not_available`.
3. Require a successful publication, registered platform and fresh access. Windows reopens through the scanner's native traversal and protected-directory policy. Android requires the exact claim, persisted read, recognized provider and a live directory document with the expected ID, type and safe flags. A short scan lease protects the probe. No children, picker, additional privileges or implicit recovery. Fail closed on busy, error or timeout.
4. Check the durable revision and live state again after the probes. The local editor reads eight folders at a time. At most 32 grants per peer bound live probe work. Listing, mutation and effective checks each admit one operation with no wait queue. The two-second per-root timeout leaves the probe slot occupied until the underlying operation returns. A stalled provider can therefore deny further access. There is no permission cache.
5. `searchScoped` takes a decision tied to the same worker, accepts no cursor, validates again and constrains both SQL branches by the immutable allowed IDs, current grant, active relationship, publication status and revision. A further filter can only narrow. The predicate precedes ranking, lookahead, counting and page construction. Revalidate again after SQL. Owner-local history remains separately searchable.
6. A future sender must revalidate after preparing the response and check `current` synchronously in the same turn as submission. Discard the entire response on any failure or change. Never serialize the local result object, cursor, grant, folder ID, path, URI or diagnostic. Only a separately reviewed minimal wire projection may leave the device.

## Races and limits

Starting a grant change invalidates earlier decisions in memory. Grant triggers and publication of shared roots advance the database revision, including a withdraw and re-grant in one millisecond. A single global revision trades occasional extra retries for a small auditable state machine. New checks are conservative while Index owns its operation slot. Index transitions invalidate in-flight checks. Global revocation still removes pins and interrupts sockets before the tombstone write. Changing one folder leaves trusted ping intact. Hiding, disabling networking, worker loss, connection closure and shutdown invalidate use.

OS access and a SQLite snapshot cannot be sampled atomically. A provider can revoke a grant immediately after a check. A replacement directory can be accessible at the same authorized location. Root checks cannot establish every historical child's existence, identity or current containment. Future retrieval must resolve the opaque ID locally, verify the current registration and both capabilities, constrain and verify the opened object, and recheck during streaming. Withdrawal cannot recall bytes already submitted or observations retained by a recipient.

Registrations are additive. A parent publication includes its indexed descendants even if a nested registration is private. Multiple records for one file or provider document retain independent root and file IDs. Withdrawing one route does not close another. Share narrower roots when a subtree must remain private. A hierarchical deny system would need reliable cross-registration identity and containment on both platforms.

See [validation](../TESTING.md#folder-sharing) and the [threat model](../THREAT_MODEL.md#folder-permissions).
