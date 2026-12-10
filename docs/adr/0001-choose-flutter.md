# ADR 0001 — Choose Flutter for Windows and Android

**Status** — Proposed for v0.1.0. The starter already uses Flutter. Production suitability still needs validation.

## Context

Both devices need the same search, pairing and transfer flows. Windows files and Android SAF documents have different permission, identity and stream semantics. Maintaining two implementations of the peer protocol would make interoperability harder to test.

## Alternatives

- Separate Kotlin and Windows desktop applications would provide direct platform access but duplicate the UI and much of the application logic.
- A shared native core with two native UIs would consolidate networking and indexing but add language bindings and two UI test suites.

## Decision

Keep Flutter for the MVP UI and Dart for platform-independent coordination. Put root selection, storage enumeration, stream opening and platform key operations behind narrow interfaces. Evaluate Kotlin and C++ only where a platform integration requires them. Review Riverpod and each proposed plugin separately.

## Rationale

The existing starter gives both targets the same development entry point. Shared Dart services allow a filename query, cancellation or peer timeout to follow the same rules on either device. Storage interfaces let tests supply fake grants and streams.

## Consequences

Native integration and packaging still need testing on both targets. A Dart `Future` alone does not move synchronous work off the UI isolate. Plan worker execution and bounded communication for scans and streamed transfers. [Flutter isolate guidance](https://docs.flutter.dev/perf/isolates)

## Validation requirements

Exercise a selected Windows directory and Android SAF tree on physical devices. Verify access after restart, loss of permission and cancellation. Measure UI responsiveness during traversal and hashing. Review any plugin's maintained platforms, worker support and ability to expose the required behavior before adopting it.
