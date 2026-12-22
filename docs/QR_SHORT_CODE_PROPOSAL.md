# Matching codes for QR pairing

**Design proposal only. Independent protocol review is pending.** Keep both 16-group comparisons in v1 and in manual pairing. No negotiation, credential, wire or storage changes in this milestone.

## Existing trust boundary

[ADR 0009](adr/0009-qr-pairing.md), QrInvitation, QrPairing and PairingPolicy describe three distinct decisions. The scan pins the PC key and exact certificate. A claim authenticates the invitation and offers over provisional mutual TLS. Only operator comparison, two approvals and the authenticated confirmation exchange allow durable trust. A person who photographs the QR can claim it with a different phone. A matching display must identify this particular exchange even if the optical secret has leaked. Device names and abbreviated key labels cannot do that.

## Candidate for independent review

Evaluate an established short authentication string (SAS) protocol with a maintained implementation, using [Matrix SAS verification](https://spec.matrix.org/latest/client-server-api/#short-authentication-string-sas-verification) and the [ZRTP commitment design](https://www.rfc-editor.org/rfc/rfc6189.html#section-4.4) as references. Their security conclusions do not automatically apply to a Seekspan adaptation.

1. Define an explicit QR v2 mode. Retain the single-use claim, exact pins, key possession checks, private network restrictions and original deadline. Lock one candidate per invitation before verification. Fail closed on version disagreement. Starting v1 must be a separate user action.
2. Within the authenticated attempt, bind a canonical, length-delimited transcript to protocol version, algorithms, roles, invitation/session and expiry, both attempt IDs, both complete public-key and leaf digests and both ephemeral contributions. Use the selected protocol’s commitment ordering so a participant fixes its contribution before learning the other one. Check the opening and key validity before displaying anything.
3. Use the protocol’s domain-separated derivation from the ephemeral agreement and transcript for a fixed-width matching display on both devices. Authenticate both long-term identity bindings with separate confirmation keys. Never display a fingerprint prefix, QR token or static PIN. Never transmit or log the displayed value.
4. Require an explicit match on both physical screens. A mismatch, replacement, timeout, hiding the app or cancellation invalidates the exchange. Rate-limit new attempts and require a fresh scan after failure. Preserve Android final confirmation, durable receipts, idempotent lost-reply recovery and private-by-default grants. A retry must refer to the identical approved transcript.

## Review gates

Select the display format and attempt limits only after independent analysis of the per-attempt impersonation probability and repeated attempts. A short comparison provides finite assurance even with perfect human checks. Require a documented risk decision, cross-platform test vectors and negative tests for photographed invitations, competing claims, reflection, replay, role swaps, substituted keys or leaves, concurrent sessions, downgrade, one-sided approval, restart and lost acknowledgements. Test leading zeroes, accessibility and explicit rejection with users. Retain full verification until the complete design and implementation pass review.
