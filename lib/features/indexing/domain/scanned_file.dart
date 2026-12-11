/// A metadata observation. The platform adapter owns the locator's syntax.
final class ScannedFile {
  const ScannedFile({
    required this.name,
    required this.extension,
    required this.locator,
    this.relativePath,
    this.sizeBytes,
    this.modifiedAtEpochMs,
    this.mimeType,
  });

  final String name;
  final String extension;
  final String locator;
  final String? relativePath;
  final int? sizeBytes;
  final int? modifiedAtEpochMs;
  final String? mimeType;
}

/// Use the final suffix, except for a leading or trailing dot.
String scanFileExtension(String name) {
  final dot = name.lastIndexOf('.');
  return dot <= 0 || dot == name.length - 1
      ? ''
      : name.substring(dot + 1).toLowerCase();
}
