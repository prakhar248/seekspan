final class IndexedFile {
  const IndexedFile({
    required this.id,
    required this.rootId,
    required this.metadata,
  });

  final String id;
  final String rootId;
  final IndexedFileMetadata metadata;
}

final class IndexedFileMetadata {
  const IndexedFileMetadata({
    required this.name,
    required this.extension,
    required this.locator,
    required this.indexedAt,
    this.relativePath,
    this.sizeBytes,
    this.modifiedAt,
    this.mimeType,
  });

  final String name;

  /// The repository stores the lowercase final extension without a dot.
  /// An empty string represents a name with no extension.
  final String extension;

  /// A private opaque value, possibly a SAF document URI.
  final String locator;
  final DateTime indexedAt;
  final String? relativePath;
  final int? sizeBytes;
  final DateTime? modifiedAt;
  final String? mimeType;
}
