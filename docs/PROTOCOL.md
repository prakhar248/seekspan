# Peer protocol v1

**Status** — Only the following diagnostic profile is implemented. Production pairing, grants, query and retrieval messages are proposals for v0.1.0.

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

## Proposed production protocol

The remaining sections describe future work. The diagnostic certificate exchange cannot enroll a production device.

## Discovery and versioning

After explicit user enablement, advertise a candidate LAN service of type `_seekspan._tcp.local.` using mDNS/DNS-SD. Use a temporary instance label, an address and port, and a TXT hint `v=1`. Keep device fingerprints, user names, root names, filenames and queries out of advertisements. A user can enter a reachable LAN IP and port when multicast is unavailable. Both paths enter the same authentication flow. [DNS-Based Service Discovery](https://www.rfc-editor.org/rfc/rfc6763)

Use HTTPS with a reviewed TLS 1.3 implementation. The major version is the first path segment, such as `/v1/search`. An authenticated peer that cannot serve that major version returns `unsupported_version`. Reject unknown routes, unsupported content types and malformed required fields. Ignore unknown optional response fields within v1. Changing the interpretation of an existing field or relaxing a security requirement requires review and a new major version if incompatible.

## Identity, pairing and access

Each installation generates its own asymmetric key pair using a system cryptography provider. Define `deviceId` as the 64 lowercase hexadecimal digits of SHA-256 over the DER-encoded SubjectPublicKeyInfo of its identity key. Use the same key for TLS client and server authentication. Display names and addresses can change. Only the authenticated public key binds messages to an identity. [SubjectPublicKeyInfo in RFC 5280](https://www.rfc-editor.org/rfc/rfc5280#section-4.1)

1. Both users open pairing locally. Each device obtains and verifies the other device's **full** fingerprint from the other physical screen, by scanning a QR code or comparing all digits manually. Record the expected remote key in a short-lived, one-use pending entry. Display the peer and require approval on each device. A mismatch or timeout clears pending state.
2. With those pending pins, establish a fresh mutually authenticated TLS connection for pairing. Each endpoint verifies proof of possession and the expected pin during the handshake. At handshake admission, bind that connection to its exact local attempt instance. A new attempt always receives a new instance, even for the same key. Keep one pending attempt locally and restrict the connection to `POST /v1/pair/confirm` with an empty JSON object.
3. On confirmation, the responder checks that the connection's bound attempt is still current, unexpired and locally approved. In one atomic operation, consume that exact attempt once and record its trusted pin. Only that successful operation may return `200 {}`. On receiving the acknowledgement, the initiator applies the same atomic check and update to its own bound attempt. Expiry, cancellation, restart, revocation, replacement or consumption invalidates the instance and closes its bound connections. On success, the responder may finish writing the acknowledgement on the consumed connection before closing it. Discard competing confirmations and queued callbacks for invalid instances. A lost acknowledgement can leave a one-sided pairing. A fresh mutual pairing repairs it. Pairing alone grants zero roots.
4. Open a **new** data connection under mutual TLS. Each side requires a current trusted pin. The serving device separately checks peer-specific root grants for search and retrieval. Check current authorization on each request, including reused connections. Disable TLS early data and initially require a full handshake on new connections. Use audited TLS and certificate processing, with explicit validation for this pinned identity model.
5. On revocation, remove or invalidate the local pin and its grants, clear any pending pairing, close existing sessions and cancel outstanding work for that peer. Ignore old approvals arriving after revocation. A replacement key creates a new device identity and requires pairing again.

## Requests and replies

Data requests carry a fresh `Seekspan-Request-Id` header (a random UUID). Echo it on the authenticated response, including errors when a valid ID is available. An ID correlates work and responses. Authorization always derives from the live connection and current grants. Discard replies for cancelled, timed-out or superseded requests. Use UTF-8 JSON for control messages and the binary format below for successful retrieval. Peers must bound input **before** decoding it.

### Search

`POST /v1/search` searches the responder's local index once. The responder never forwards the query. In this exchange, one shareable PDF matches the requested filename substring and extension.

```json
{"query":"budget","extension":"pdf","limit":25}
```

```json
{
  "results": [
    {"fileId":"9c135db37ed6c7a999a25f8040214ee0","name":"Budget.pdf","sizeBytes":41208}
  ],
  "truncated":false
}
```

| Field | Proposed semantics |
| --- | --- |
| `query` | Literal substring of the display filename. Treat search operators and wildcard characters as ordinary text. |
| `extension` | Optional final extension without a leading dot. Match the entire extension. Apply both predicates when supplied. An extension-only query is valid. Reject requests with neither a nonempty query nor an extension. |
| Matching | Apply the same case-insensitive comparison locally and remotely. Freeze Unicode normalization, folding and dotfile rules with shared fixtures before interoperability testing. |
| `limit`, `truncated` | Proposed range 1–100, default 25. Set `truncated` if eligible matches exceed the count or encoded response budget. An empty successful search returns an empty array. There is no cursor in v1. |
| `fileId` | A random opaque 128-bit identifier encoded as 32 lowercase hex digits. It is scoped to the owner device and cannot be reused for a different file after retirement. |
| `name`, `sizeBytes` | A display-only filename and a nonnegative indexed byte count or `null` when unknown. Treat the size as a hint. Send only rows currently eligible under the requesting peer's grants. |

The initiator attaches the authenticated responder's `deviceId` to each result. Aggregate by `(deviceId, fileId)`, even when display names coincide. Keep successful responses if another device fails and surface each peer's completion, timeout or failure separately. Do not persist remote result catalogs for offline search.

Proposed decoder caps are 4 KiB per search request, 256 UTF-8 bytes per query, 64 per extension, and 256 KiB per encoded response. Enforce deadlines and bounded fan-out at the origin and concurrency limits at the responder. Determine final budgets on both target devices.

### File retrieval

`GET /v1/files/{fileId}/content` pulls a file after the receiving user selects a result and a destination. Either device can initiate this operation. The request has no body, source path, content URI or destination field. The owner resolves the identifier locally, rechecks the live grant, restricts the opened object to the approved root, and checks readable source state. Return the same `not_available` for an unknown, inaccessible, stale or unshared identifier.

The proposed success response is `200 application/vnd.seekspan.file-v1`. Use an identity-encoded, self-delimited HTTP message (known Content-Length, valid chunked framing, or a correctly ended HTTP/2 stream). The body is the file bytes immediately followed by **exactly 32 bytes** of binary SHA-256 digest computed over those bytes. A zero-byte file still carries its digest. The optional `Seekspan-File-Size` header is a decimal file byte count from the opened source, excluding the digest. Omit it when the provider cannot supply a size.

- The sender opens the source once, streams bounded chunks and hashes the bytes it sends. Abort on read failure, detectable source change, loss of access or cancellation. Never append a successful digest after a read failure.
- The receiver reserves the last 32 bytes of the body while writing and hashing previous bytes in private temporary storage. Check its local byte and space limits throughout, including when size is unknown. Display received file bytes and, when available, the expected total. For a complete message, verify the digest and any declared size before publishing.
- The receiving user chooses the destination. Treat a remote name as display text. Create a new file by default. Permit replacement only with explicit user approval and an adapter that can atomically replace the existing file with verified bytes. Otherwise require a fresh destination. For SAF publication that requires a copy, verify a private copy first, then write to a newly created document. On publication failure clean incomplete output where the provider permits, preserve existing files, and report the outcome. No successful completion is shown until publication finishes.
- Cancelling closes the request or stream. Both sides release handles and delete temporary output. Midstream failure ends the stream, even when the HTTP status has already been sent. A truncated message, bad digest or size mismatch fails the transfer. A retry starts from byte zero after a fresh authorization check.

## Errors and retries

Before a successful body starts, return the HTTP status and a bounded JSON object on authenticated routes. Only return stable, localizable codes. The requester can generate UI text locally. A stale search result, for example, produces the following response with HTTP 404.

```json
{"error":{"code":"not_available","retryable":false}}
```

| HTTP | Code | Receiver action |
| --- | --- | --- |
| 400 / 413 | `invalid_request` / `limit_exceeded` | Correct the fields or reduce the requested work. |
| 403 | `forbidden` | Stop this operation. Current peer policy disallows it. |
| 404 | `not_available` | Drop or refresh the selected result. |
| 404 | `unsupported_version` | Stop negotiation and show incompatibility. |
| 429 / 503 | `busy` / `temporarily_unavailable` | A bounded retry with backoff is permissible while the user still wants the result. |
| 500 | `internal_error` | Report a generic peer failure without disclosing local details. |

Reject authentication failures at the transport boundary. No application error body is required before a trusted channel exists. A TLS failure, timeout, lost network, user cancellation or integrity failure is a local outcome with its own UI state. Suppress peer paths, URIs, queries, stack traces and key material in all errors.

## Decisions to validate

Exercise both client/server role permutations on Windows and Android before stabilizing v1. Review platform-backed TLS key use, double-sided out-of-band approval and interrupted pairing, untrusted discovery input limits, Unicode fixtures, binary framing, midstream revocation, unknown-size SAF reads and provider publication failures. Select the service type, numerical limits and library bindings after those tests. The architecture, risks and planned tests are recorded in [Architecture](ARCHITECTURE.md), [Threat model](THREAT_MODEL.md) and [Testing](TESTING.md).
