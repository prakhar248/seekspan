import 'scanned_file.dart';

enum ScanOperation { validateRoot, enumerateDirectory, inspectEntry, worker }

enum ScanIssueKind {
  unsupportedPlatform,
  unsupportedRoot,
  unsafeEntry,
  notDirectory,
  privateStorage,
  privateStorageUnavailable,
  accessDenied,
  disappeared,
  changed,
  ioFailure,
  workerFailure,
}

/// Suitable for diagnostics. Contains no locator, filename or OS message.
final class ScanIssue {
  const ScanIssue(this.operation, this.kind);

  final ScanOperation operation;
  final ScanIssueKind kind;
}

final class ScanProgress {
  const ScanProgress({
    this.filesDiscovered = 0,
    this.directoriesVisited = 0,
    this.filesSkipped = 0,
    this.directoriesSkipped = 0,
    this.errors = 0,
  });

  /// The number of eligible file observations produced by the worker.
  final int filesDiscovered;

  /// Includes the root and directories where enumeration failed.
  final int directoriesVisited;
  final int filesSkipped;
  final int directoriesSkipped;
  final int errors;
}

/// Immutable observations and diagnostics from one bounded block of work.
final class ScanBatch {
  ScanBatch({
    required Iterable<ScannedFile> files,
    required Iterable<ScanIssue> issues,
    required this.progress,
  }) : files = List.unmodifiable(files),
       issues = List.unmodifiable(issues);

  final List<ScannedFile> files;
  final List<ScanIssue> issues;
  final ScanProgress progress;
}
