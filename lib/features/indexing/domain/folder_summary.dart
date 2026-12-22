import '../application/indexing_session.dart';
import 'indexed_root.dart';

/// Only display metadata crosses into the presentation layer.
class FolderSummary {
  const FolderSummary(
    this.id,
    this.name,
    this.files,
    this.lastSuccess,
    this.outcome, {
    this.needsIdentityRefresh = false,
  });
  factory FolderSummary.registered(IndexedRoot root) =>
      FolderSummary(root.id, root.displayName, 0, root.lastIndexedAt, null);
  final String id;
  final String name;
  final int files;
  final DateTime? lastSuccess;
  final IndexOutcome? outcome;
  final bool needsIdentityRefresh;

  FolderSummary withOutcome(IndexOutcome value) => FolderSummary(
    id,
    name,
    files,
    lastSuccess,
    value,
    needsIdentityRefresh: needsIdentityRefresh,
  );

  String? get warning => switch (outcome) {
    IndexOutcome.unauthorized => 'Access lost or folder unavailable',
    IndexOutcome.rootFailed => 'Folder unavailable',
    IndexOutcome.unresolved =>
      'Could not confirm changes. Reopen Seekspan to check your folders.',
    IndexOutcome.interrupted => 'Scan interrupted',
    IndexOutcome.cancelled => 'Scan cancelled',
    IndexOutcome.incomplete => 'Incomplete scan',
    IndexOutcome.busy => 'Scanner busy. Try again shortly',
    IndexOutcome.success || null => null,
    _ => 'Scan failed. Check access and retry',
  };
}
