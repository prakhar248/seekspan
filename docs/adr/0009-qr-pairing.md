# ADR 0009 — Temporary Windows invitation and Android camera

**Status** — Implemented for connection checks. Extends [ADR 0008](0008-production-pairing.md). [Wire format](../PROTOCOL.md#qr-bootstrap-v1) · [Acceptance](../TESTING.md#qr-pairing) · [Threats](../THREAT_MODEL.md#qr-pairing)

## Decision

Use an optical channel to select one endpoint and pin the full Windows key and leaf. This removes the need to select an untrusted discovery record and synchronise two manual broadcasts. Preserve the manual directed exchange for inaccessible cameras and other supported devices. Local networking still starts off. The owner explicitly confirms networking on the sole eligible address or chooses a connection when several private IPv4 addresses qualify. The QR path does not resolve names, follow links or search other interfaces.

```mermaid
sequenceDiagram
    participant W as Windows
    participant A as Android
    W->>W: Select interface and create five-minute session
    W-->>A: Optical invitation including two hashes and random key
    A->>A: Validate version, fields, deadline and destination
    A->>W: UDP Q1 public session ID, phone attempt and public leaf bundle
    W->>W: Validate bundle and reserve a claim-only pin
    W-->>A: UDP R1 new host attempt, phone attempt and public bundle
    A->>A: Verify Windows SPKI and certificate hashes
    A->>W: Fresh mutual TLS 1.3 with exact leaf checks
    A->>W: Protected claim with HMAC over invitation and both offers
    W->>W: Check live session, pins and proof, then consume once
    W-->>A: Correlated claimed acknowledgement
    W->>W: Compare full phone fingerprint and approve
    A->>A: Compare full PC fingerprint and confirm
    A->>W: Finish over a new pinned mutual TLS connection
    W->>W: Check live approval and deadline, commit receipt
    W-->>A: Authenticated committed acknowledgement
    A->>A: Check live attempt and commit local receipt
```

The camera authenticates only what the operator sees. A photographed invitation can be claimed by someone else. TLS proves possession of the offered device keys. Only comparison on both physical screens identifies the intended installations. The host closes the public socket, drops every provisional admission and clears its mutable token on consumption. Verification starts with a different admission object. A cancelled session cannot be reopened from a stored token. Garbage collection, native frame buffers, graphics caches and platform messages prevent a guarantee of memory erasure.

Android initiates final confirmation so Windows can enforce its original deadline on receipt. The existing receipt retry applies to a lost final acknowledgement. A missing claim response requires cancellation and a fresh code. After either side submits a local SQLite write it cannot be recalled. Check both lists after any interruption. Revoke a one-sided record before a fresh pairing. The schema, keys, trust capacity, endpoint independence and ping-only boundary are unchanged.

## Dependencies

- [qr 4.0.1](https://pub.dev/packages/qr/versions/4.0.1) is BSD-3-Clause, pure Dart, supports Windows and requires Dart 3.13 or newer in the 3.x series. The project uses Dart 3.14.2. Only the existing meta package is needed. The painter uses medium error correction, whole physical pixels, four blank modules and fixed black on white. [qr_flutter 4.1.0](https://pub.dev/packages/qr_flutter) adds a rendering wrapper with an older release history.
- [CameraX 1.5.3](https://developer.android.com/jetpack/androidx/releases/camera#1.5.3) camera-camera2, camera-lifecycle and camera-view provide rear-camera control, binding and preview. This stable AndroidX line works with the current SDK configuration. [ZXing core 3.5.4](https://github.com/zxing/zxing/releases/tag/zxing-3.5.4) is a bundled Java decoder with limited upstream maintenance. Both use Apache-2.0. Monitor decoder fixes and review dependencies before distribution. Only the QR reader runs. The [latest-frame strategy](https://developer.android.com/media/camera/camerax/analyze) bounds analysis to one worker. No ML download or scanning service is needed.
- [mobile_scanner](https://pub.dev/packages/mobile_scanner) is maintained and provides a bundled Android option. Its documentation estimates 3–10 MB for bundled ML Kit. [ML Kit terms](https://developers.google.com/ml-kit/terms) describe usage metrics. This application avoids that dependency and its model lifecycle. Camera access is optional and requested on opening the scanner. No gallery, capture file, background service, analytics or new storage access is needed.

The platform view shares the existing activity. Opening a separate activity would hide Flutter and tear down networking. A paused preview terminates, the camera is unbound on disposal or first result, and another attempt requires user input. The selected interface must remain reachable. A changed Wi-Fi network with an identical address and interface index can escape the existing poll.
