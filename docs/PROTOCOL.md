# Peer protocol v1

**Status** — Production pairing, authenticated ping and authorized live filename search are implemented. The isolated lab retains a different certificate profile. Permission editing remains local. Single-file retrieval is enabled for eligible results.

## Implemented diagnostic profile

The separate lab accepts only canonical dotted-decimal RFC 1918 IPv4 and a decimal port 1–65535. The operator must select a real local address and a different peer in the same /24. Exclude .0, .255, public, wildcard, DNS, IPv6 and loopback addresses. Tests have a distinct loopback constructor. The /24 check is a conservative subset policy for the tested hotspots. It does not prove a physical interface, prefix or peer identity. Confirm the selected private network independently. Use an exact TCP bind, source-bound connects and the configured peer IP for admission. Recheck interface index and address every second for multicast and every two seconds for the listener. On loss, stop the affected service. Reprovision changed addresses explicitly.

### Discovery on the wire

Use [mDNS](https://www.rfc-editor.org/rfc/rfc6762) and [DNS-SD](https://www.rfc-editor.org/rfc/rfc6763) on 224.0.0.251 UDP 5353. Only multicast reception uses wildcard binding. Join and select egress on the specified interface. A zero-ID PTR question browses `_seekspan._tcp.local.`. Each start chooses `ss-` followed by 24 random lowercase hex digits. A single authoritative answer contains the following four records.

| Record | Content |
| --- | --- |
| PTR | Service type to temporary instance under that type |
| SRV | Same instance to temporary label under `.local.` and the selected TCP port |
| A | Temporary hostname to the selected private IPv4 address, required to match the packet source |
| TXT | Only `v=1` on the instance. Other positive 1–3 digit versions are shown as incompatible observations. |

Ignore self, malformed packets, extra fields, partial records and unrelated sources. No device name, stable fingerprint, account, grant, file information or query is advertised. The OS may independently advertise other services. Refresh the complete record and query about every five seconds. Rate-limit announcements to once per second. Treat a zero-TTL PTR from the observed address as departure. Expire silently lost peers after at most 15 seconds without refresh. Track at most 32 labels, replacing only transient observations and evicting the least recently refreshed. These limits allow missed packets on a small LAN. There is no persistent cache, automatic dial, system DNS fallback or trust transition.

Accept at most 64 datagrams per second of up to 1,400 bytes for processing. A [zero-byte send](https://api.dart.dev/dart-io/RawDatagramSocket/send.html) retains at most one pending datagram for one writable retry. The next refresh can repair a dropped hint. This limited profile does not claim general Bonjour interoperability, full mDNS probing, split-packet resolution or background availability.

### Authenticated HTTPS

Both endpoints require [the synthetic TLS 1.3 policy](adr/0007-peer-identity-and-diagnostics.md). Verify the fixed SAN and the exact out-of-band DER on the client. Require a client certificate and verify its exact provisioned DER on the server. Check validity on both. A new certificate always needs a new pin. Only after verification, accept one strict HTTP/1.1 message per connection. Use CRLF lines and one blank line before the body.

```http
POST /v1/ping HTTP/1.1
Host: diagnostic.seekspan.invalid
Content-Type: application/json
Seekspan-Request-Id: ec45ab21-88fe-4ba5-97ef-10be16e5b1fe
Content-Length: 15
Connection: close

{"type":"ping"}
```

A success starts with `HTTP/1.1 200 OK`, omits Host, repeats the other headers in order including the same random UUIDv4, and returns exactly `{"type":"pong"}`. The route carries the protocol version. Only these canonical JSON bytes are accepted. Optional headers, alternate casing or whitespace, duplicate fields, chunking, compression, redirects, connection reuse and other routes are unsupported. This intentionally narrow decoder is specific to the diagnostic peers.

Authenticated invalid requests return 400 `invalid_request`, excessive length returns 413 `limit_exceeded` and a different numeric major version returns 404 `unsupported_version`. The body is `{"error":{"code":"invalid_request","retryable":false}}` with the corresponding fixed code. Include the ID when validated. The client treats an unexpected status, body or ID as protocol failure. TLS failure, truncation, disconnect and timeout can close without a reply.

Allow four inbound connections including handshakes, a requested TCP backlog of four and two outbound attempts per transport. Reject overflow immediately. Allow three seconds separately for TCP connect, TLS and the whole exchange including idle time. Limit each direction to 1,024 header bytes and 256 body bytes before decoding. A normal exchange needs less than 256 bytes total per direction. Small absolute budgets limit slow peers and avoid accumulating work behind them. Close on completion, timeout, short write or shutdown, retaining the underlying TCP handle during TLS. No retry loop or file route exists.

## Production pairing v1

Use the same selected private IPv4 /24 policy and [discovery profile](#discovery-on-the-wire). Bind the service on TCP 47281. The manual path asks both owners to choose the other endpoint. The [QR alternative](#qr-bootstrap-v1) selects the endpoint optically. A manual address uses the same filters. Discovery version 1 signals a possible peer only. This profile uses a different TLS name and certificate from the lab. No lab control files are accepted. [Design and recovery](adr/0008-production-pairing.md)

### Public offer

On **Exchange public identities**, generate a random UUIDv4 using Random.secure and bind UDP to the selected local IPv4 address and service port for up to 45 seconds. Send one directed public offer per second and one final copy on successful import. The other party must start the same operation independently. Accept at most eight datagrams per second, only the selected source address and port and at most 1,337 bytes. The first candidate consumes the exchange. Loss can require restarting both sides.

The offer contains a 36-character lowercase UUID, LF and a canonical ASCII JSON object up to 1,300 bytes. No whitespace, duplicates, extra fields, display names or secrets. Keys in order are `version` (1), `spki` (base64 DER), `deviceId` (64 lowercase hex digits), `protocol` (1), `issued` (integer UTC epoch seconds), `serial`, `r`, `s` (minimal positive lowercase hex strings), `certificate` (base64 DER) and `certificateId` (64 lowercase hex digits). The two hashes cover SPKI and certificate respectively. The random serial and ECDSA signature components are public X.509 values. Exact re-encoding validates the entire object. Bounds keep each message within an ordinary Ethernet MTU including UDP and IPv4 overhead.

Require uncompressed P-256 SPKI, ECDSA with SHA-256 and the production v3 self-signed leaf with subject and issuer CN `Seekspan peer v1`, critical empty BasicConstraints (CA=false), client/server EKU, no optional KeyUsage and DNS SAN `peer.seekspan.invalid`. Validity runs from issue minus five minutes to issue plus 730 days, exclusive at the end. Reconstruct and compare the complete DER, verify the self-signature, confirm both digests, enforce current validity and reject self-pairing. Check again at admission. An imported offer is public, replaceable and untrusted. Both people must verify all 16 groups of four hex digits against the opposite device's local display.

### Authenticated decisions

Use a fresh TLS 1.3 context on each TCP connection. The client trusts only its expected leaf, verifying the fixed production SAN. The server requests and **requires** client certificates with the currently admitted leaves only. Both sides check the actual peer DER, validity and the live admission instance before HTTP processing. An approved pending leaf is restricted to the chosen source IP and pairing messages. A trusted leaf can move between permitted IPs. A pre-commit socket never gains ping privileges.

Reuse the canonical one-message [HTTP framing](#authenticated-https) with Host `peer.seekspan.invalid`, a new correlated request UUID and the same 1,024-byte header and 256-byte body bounds except for the bounded QR claim, search and retrieval profiles below. The production routes are strictly limited to the following.

| Request | Body and response |
| --- | --- |
| `POST /v1/pair` | Compact JSON array of five strings in fixed order. Action, sender device ID, receiver device ID, sender attempt UUID and receiver attempt UUID. Request actions are `confirm` and `reject`. The 200 reply preserves the four identifiers in the original order and substitutes `committed` or `rejected`. The decoder also recognizes `pending` as a non-success. Manual pairing admits no candidate pin before approval. QR bootstrap has a distinct claim-only admission. |
| `POST /v1/file/retrieve` | One [binary pull](#file-retrieval) from an eligible search row. |
| `POST /v1/search` | Trusted connection plus separate effective grants. See [Search](#search) for the route-specific body limits. |
| `POST /v1/ping` | Same exact ping and pong as the lab. Both sides need an active trusted admission. No identity, index information, permissions, file data or counts appear in the body. |

Close on any authentication, framing, scope or timeout failure. A trusted search can return a uniform denial. No redirects or unprotected HTTP. An approved negative decision can close the connection before a reply is delivered. Rejection before verification stays local. Treat connection loss as inconclusive.

### QR bootstrap v1

[Sequence and rationale](adr/0009-qr-pairing.md). No extra listening port. Both users enable the selected interface. The canonical printable ASCII JSON array below has nine fields, no whitespace, fixed order and at most 400 bytes. Placeholders describe values.

```text
["seekspan-pair",1,hostLabel,"ipv4:47281",hostKeyHash,hostLeafHash,sessionId,expiresMs,token]
```

Use unpadded canonical base64url for label bytes, token and proof. Labels contain at most 48 UTF-8 bytes of Unicode letters, marks, numbers, ASCII spaces and `._()-`. Require a letter or number and no leading or trailing space. Invalid local labels fall back to the platform. Hashes use 64 lowercase hexadecimal SHA-256 digits covering the canonical SPKI and complete leaf DER. Use independent Random.secure UUIDv4s for the public session and each attempt and 32 independent secure random bytes for the token. Expiry is integer UTC Unix milliseconds. Android requires a positive remaining lifetime at most 300 seconds. The address must be canonical, distinct, private, within the selected /24 and on port 47281. Reject invalid input before dialing. No discovery fallback or redirection.

1. Windows opens the selected UDP socket while displaying the invitation. Android sends `Q1 LF sessionId LF phoneAttempt LF phoneBundle` to that endpoint. The reply is `R1 LF hostAttempt LF phoneAttempt LF hostBundle`. LF stands for one line feed, without spaces. At most 1,377 bytes per message. Use the public offer validation above. Android requires the expected address, port and echoed UUID. It retries once per second for six seconds. No optical token, MAC, decision or device label appears here.
2. Allow eight reads per second and one bundle validation at a time. Windows permits at most 16 correctly addressed proposals per invitation, two provisional candidates for 12 seconds each, one per source address or identity, and four failed well-formed proof attempts. Retries for an identical candidate reuse the host attempt UUID. A trusted key cannot replace its pin. The same production TLS and connection limits apply to provisional admissions. A provisional leaf cannot ping, approve, reject or confirm.
3. Android requires both scanned hashes on the validated Windows bundle before TLS. After mutual TLS and exact DER validation, construct the proof with Pointy Castle HMAC-SHA256, keyed by the optical token. Input is canonical ASCII JSON `["claim","seekspan-pair",1,hostLabel,"ipv4:47281",hostKeyHash,hostLeafHash,sessionId,expiresMs,phoneKeyHash,phoneLeafHash,phoneAttempt,hostAttempt,phoneLabel]`. Fields reuse the optical encoding. This binds the invitation, both exact identities and both fresh attempts at application level. TLS provides channel integrity. No TLS exporter is assumed.
4. Send `["claim",phoneKeyHash,hostKeyHash,phoneAttempt,hostAttempt,proof,phoneLabel]` on the existing protected `/v1/pair` route. Only production pairing requests have the higher 384-byte framing limit. Other canonical messages retain their existing sizes. Windows validates the current pin, attempt IDs, deadline and proof, then consumes synchronously. The five-field reply uses `claimed` or `rejected`, preserving identifiers and request UUID. It never echoes a proof or label.
5. Created → active → claimed → verifying → approved → confirming → committing → paired. The claim clears the token and provisional pins before opening verification. Expired, cancelled, rejected and failed attempts need a fresh code. Refresh replaces the prior session, even during startup. A missing claim reply may leave Windows verifying. Cancel there before starting again. Only unresolved final confirmation can retry the same approved attempt.
6. Keep the earlier of the wall and elapsed deadlines, including approval time. Windows samples elapsed time before issuance and caps the lifetime at five minutes independently of the scanner clock. Once either deadline has been observed to expire, changing the wall clock cannot revive that session. Android initiates final confirmation and Windows is the responder. Apply the existing local commit, bounded receipt recovery and revocation rules. Store only the normal trusted peer and its two confirmation UUIDs. The separate QR session ID, endpoint, labels, token and proof have no storage fields.

### Manual state transitions

1. Off → selected interface → explicitly selected address → public exchange → verification pending. Advertisements never make this transition on their own. Only one exchange or verification attempt at a time.
2. Compare all groups, explicitly approve on each device and choose **Finish pairing** on one. Each side has an independent, five-minute monotonic attempt lifetime starting on import. The listener pins only approved candidates. A mismatched pair of attempt IDs cannot commit. Cancellation, rejection and expiry remove pending state and interrupt sockets. A restart discards all pending state.
3. The responder validates both identities and attempts against this connection, closes cancellation, submits one conditional SQLite write and acknowledges only a successful local commit. The initiator repeats its own live checks after a matching acknowledgement and then commits. Simultaneous confirms converge on a single write per installation. Only a fresh connection admits a new trusted role.
4. A missing reply leaves an unresolved origin. Retry with the same attempt IDs and a fresh request UUID. A committed responder can repeat its acknowledgement for that exact receipt for five minutes from commit, including after restart. A receipt cannot create or reinstate trust. After timeout or restart without the pending attempt, inspect both lists, revoke any surviving one-sided record and start again.
5. Local revocation immediately fences the peer, closes active connections and writes a durable tombstone. A failed or silently ignored write leaves a retryable local block. A retry that changes no row must verify the existing tombstone before reporting success. No remote notification or acknowledgement is required. [Failure matrix](adr/0008-production-pairing.md#local-commit-and-recovery)

Admission allows four inbound connections including pending handshakes, up to twelve admitted starts per second and two outbound slots. The UI runs one exchange or check at a time with a one-second retry floor. The three-second TCP, TLS and application deadlines are independent. Up to 16 active trusted peers bound the server context. No pending attempts are persisted.

## Local authorization boundary

[Folder permissions](adr/0010-peer-root-sharing.md) add no routes or wire fields. Discovery, public offers, QR claims, approval messages, confirmation receipts and trusted ping reveal no grants. Keep local consent operations inaccessible to the network.

Only the production inbound transport creates the identity after checking the exact TLS leaf and current trusted admission. No client-supplied identity, source, root selector, sort expression or SQL is accepted. The local sharing service checks the current relationship, coordinator and durable revision and intersects live native access with grants. Both SQL streams apply the restriction before ranking and limiting. An empty scope never runs an owner query. Recheck the original decision after encoding and test its live generation in the same synchronous call as TLS submission. See [ADR 0011](adr/0011-live-federated-search.md).

## Requests and replies

### Search

`POST /v1/search` uses one fresh pinned connection and the existing UUIDv4 `Seekspan-Request-Id` header. The route carries the protocol version. The response must echo the request ID exactly. Use the production HTTP headers in their usual order with Content-Length counting UTF-8 bytes. Reject malformed, unsupported, duplicate, noncanonical, extra or mistyped fields by closing. No compression, redirects, trailing bytes in a frame or connection reuse. The isolated diagnostic decoder rejects the route.

Use compact arrays in Dart jsonEncode form, without a BOM, objects, whitespace outside strings or alternate escapes. Limit nesting to three arrays before decoding. An example exchange follows.

```json
["budget",".pdf",20,null]
```

```json
[[["9c135db37ed6c7a999a25f8040214ee0","Budget.pdf",41208,null]],null]
```

- A request occupies at most 4,096 bytes. Fields in order are a nonblank literal filename term, nullable final-extension filter, page size from 1 to 20, and nullable continuation. Each input string for matching accepts at most 512 UTF-16 code units and well-formed scalars without NUL. The term also has a 1,536-byte cap and the filter a 128-byte cap. Trim terms and fold only ASCII A–Z. Trim and lowercase the extension, remove one leading dot and reject further dots. Empty means extensionless. Null means all extensions. See [filename semantics](adr/0006-local-filename-search.md).
- A 200 reply occupies at most 6,144 bytes. A successful pair of fields contains the array of rows and a nullable next handle. Each row is a lowercase 32-hex opaque ID, original basename, nullable nonnegative integer size in bytes and nullable integer UTC epoch milliseconds within Dart DateTime range. Integers use signed 64-bit range. Limit names to 512 UTF-16 code units and 1,536 bytes. Reject empty or dot names, slash, backslash, colon, C0, DEL, C1, U+061C, U+200E–200F, U+2028–202E, U+2066–2069 and invalid scalars. Unsafe metadata fails the page closed.
- Recompute extension and exact, prefix or substring classification from the basename. Validate query consistency, page size, unique IDs, strictly increasing band, folded UTF-8 name and ID order, including across loaded pages. An optional fifth string is a fresh 32-lowercase-hex retrieval reference on eligible rows. Omission leaves the result search-only. Older four-field decoders reject extended pages. A legacy reply supplies no attribution, trust, root label or ID, locator, content or total count. Use the authenticated peer and local registry.
- An authorized empty result is `[[],null]`. Denials, invalid or expired continuation state and unavailable scope share `["not_available"]`. A connection failure may instead close without a response. No root-specific errors.
- A page can end early at the byte budget. A non-null successor requires at least one hit. Continue with exactly the same inputs and that 32-lowercase-hex handle. Never supply a local keyset. Handles expire after two minutes, are single use and subject to eviction. Bind the v1 query, limit, relationship, effective root IDs, revision and publication as described in [the pagination contract](adr/0011-live-federated-search.md#continuations-and-consistency). A change requires a fresh search. No forwarding to third devices.

### Image text extension

The explicit profile marker is the fifth request array element, the JSON string "ocr1". The first four fields, /v1/search, mutual TLS and frame limits stay unchanged. Four-element requests receive only legacy results. Older servers reject the extended request. Upgrade both peers. The federated client requests this profile for eligible terms. No automatic retry on a weaker transport.

An image-only row has six elements in order, [file ID, basename, size, modified ms, retrieval reference or null, snippet]. Use the existing four or five fields for filename matches. Derive the last tier only when the basename does not match, the profile was requested and the snippet literally contains the folded query. Reject malformed scalars, controls, directional overrides, more than 160 scalars or more than 640 UTF-8 bytes. The existing 6,144-byte page cap still applies. Highlight as plain text. OCR accuracy and a peer's assertions are untrusted.

Search capability is necessary. The OCR SQL branch also requires image_text on the same peer and registration, default zero for all prior grants. A download still needs retrieve_file, an offer, and fresh live access. Bind the profile and local OCR revision to server-held continuations. Discard a stale response before final authorization. When a folder has an image search grant, changes to its indexed text advance a separate revision. Ordinary recognition updates leave transfers running. Permission changes retain the established sharing revision and synchronous final write fence. Only the bounded excerpt is exchanged. It may contain the entire text of a short image. Do not send confidence, engine, identifiers for local storage or posting lists.

### File retrieval

Send `POST /v1/file/retrieve HTTP/1.1` through a fresh production TLS connection. Use the production JSON request headers with a random UUIDv4. That ID **is** the transfer ID. The request body is exactly 71 ASCII bytes, two canonical lowercase 32-hex strings in file ID then reference order. No path, URI, destination, peer assertion or range. For example

```json
["9c135db37ed6c7a999a25f8040214ee0","2d75cde45ef34bc4b41b663031aadc95"]
```

Keep at most 2,048 opaque references in insertion order per source. Accept them for ten minutes of elapsed time, subject to eviction. Bind the search observation to the trusted key, current relationship, file ID, registration and sharing revision. Clear on shutdown or revocation. Repeat the full [live checks](adr/0012-verified-retrieval.md). A reference only identifies a result. Unknown, stale, unauthorized, inaccessible and occupied requests get the same empty 404 or a closed connection. Reject invalid inputs and pending pins by closing. No lookup errors or local names in a reply.

A successful response for an empty file starts as follows, with CRLF and a terminating blank line.

```http
HTTP/1.1 200 OK
Content-Type: application/vnd.seekspan.file-v1
Seekspan-Request-Id: ec45ab21-88fe-4ba5-97ef-10be16e5b1fe
Content-Length: 32
Connection: close

```

- Require exactly those ordered fields with the original UUID. The denial variant uses `404 Not Found` and length 0. Known file length N from the search must match the opened source and be between zero and 8 GiB inclusive. Refuse unknown lengths. Success length is decimal N+32. No separate control frames, compression, chunked encoding or reuse.
- Read exactly N bytes, then 32 raw bytes of SHA-256 over that content, then require transport EOF. One response per verified connection binds the terminal digest to that request. Abort on a changed source, failed revalidation, short read, different digest, truncated frame, surplus data, wrong ID or cancellation. Never append a digest on failure. There is no remote save acknowledgement.
- Use at most 64 KiB per native read/write, one outstanding pull and one outstanding sink write. Honor partial TLS writes using readiness notifications. Disable further read notifications while the consumer works. Hash on storage workers. One source and one destination slot per installation, no transfer queue. The existing TCP/TLS limits and three-second request admission remain. After recognition allow 15 seconds without positive send/read progress, four hours overall for the exchange (about 0.57 MiB/s at the cap), and the stricter source probe-age limit. Connection shutdown interrupts pending socket waits.
- Cancel by closing. A receiver verifies before publication and stops accepting cancellation as the local save begins. Retry starts a new request at byte zero. Search again if the reference expires or the address or policy changes.

### Live admission during file sends

There is no change to the wire format. The source checks the original pin, connection, local epoch and index generation on each partial TLS write. A stalled writer must renew stale evidence before submitting more. Full authorization is repeated after open, at chunk boundaries after one second and before the digest. It cannot be used at two seconds of age. Each transfer recheck can wait at most 250 ms total across competing checks or listings. Recheck on every wake, then require a fresh independent decision.

For an Android source, also require a session-specific persisted read and owner check before the header, after at most 256 KiB of content, when a sample reaches 250 ms of age and before the trailer. Age starts when requesting the sample. No periodic probes are needed while idle. Failed checks interrupt the stream. The receiver rejects missing terminal bytes even if all expected content arrived. See [measurements](SECURITY_AUDIT.md#android-grant-loss).
