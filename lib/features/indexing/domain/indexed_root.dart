enum IndexedPlatform { windows, android }

enum IndexedRootStatus { pending, indexed, inaccessible }

final class IndexedRoot {
  const IndexedRoot({
    required this.id,
    required this.displayName,
    required this.locator,
    required this.platform,
    required this.createdAt,
    this.safOwner,
    required this.lastIndexedAt,
    required this.status,
  });

  final String id;
  final String displayName;

  /// Private opaque value. A Windows path and a SAF tree URI have different
  /// access semantics and must be interpreted by their platform adapters.
  final String locator;
  final IndexedPlatform platform;
  final String? safOwner;
  final DateTime createdAt;
  final DateTime? lastIndexedAt;
  final IndexedRootStatus status;
}
