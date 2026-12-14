# ADR 0004 — Authenticate peers and authorize each operation

**Status** — [ADR 0008](0008-production-pairing.md) implements pairing and authenticated connectivity. Remote file authorization remains a proposal for security review.

## Context

Any device on the LAN can advertise a service or occupy an address previously used by a paired peer. The file owner needs to verify a device's identity and decide what that device may search or retrieve.

## Alternatives

- A name, IP allowlist or trust on first use gives the user no independent way to verify the initial peer.
- A private certificate authority can issue trusted device certificates but introduces enrollment, CA-key custody and recovery work for personal devices.

## Decision

Propose an installation-specific key pair and a restricted pairing endpoint. On each device, obtain the other device's full public-key fingerprint out of band and approve it as a pending pin. Use an established TLS implementation to prove possession of both expected keys during a pairing-only mutual TLS handshake. Confirm pairing on that connection, then require a fresh pinned mutual TLS connection for data requests. Discovery and manual addressing supply endpoint candidates only. Check the authenticated identity against current local grants for each operation. [Proposed protocol](../PROTOCOL.md)

## Rationale

Independent confirmation can bind the key seen on the network to the device in the user's possession. Authorization at the source can restrict a paired device to particular roots and operations and can take effect when permission changes.

## Consequences

Pairing requires access to both devices or an independently authenticated channel. Loss or replacement of a key requires verification again. Local revocation must disable future access and stop existing streams. A prior recipient may retain files already copied. Platform-protected private keys and the chosen TLS stack must work together without sensitive key material in logs, source or the index.

## Validation requirements

Review the pairing protocol and full-fingerprint UX before settling the wire format. Exercise mismatched keys, one-sided confirmation, expiry, restarts and stale trust records. Confirm that pairing endpoints cannot return file metadata, unauthorized requests fail closed, session reuse respects revocation, and revocation interrupts an active transfer. Verify private-key custody on Windows and Android. [Threat model](../THREAT_MODEL.md)
