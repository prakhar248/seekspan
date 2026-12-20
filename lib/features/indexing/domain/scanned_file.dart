import '../../../core/filename.dart';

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
    this.objectEvidence,
  });

  final String name;
  final String extension;
  final String locator;
  final String? relativePath;
  final int? sizeBytes;
  final int? modifiedAtEpochMs;
  final String? mimeType, objectEvidence;
}

/// Use the final suffix, except for a leading or trailing dot.
String scanFileExtension(String name) => finalExtension(name);
