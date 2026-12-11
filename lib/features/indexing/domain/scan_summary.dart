import 'scan_event.dart';

enum ScanStatus { complete, incomplete, cancelled, rootFailed }

final class ScanSummary {
  const ScanSummary(this.status, this.progress, {this.terminalIssue});

  final ScanStatus status;
  final ScanProgress progress;
  final ScanIssue? terminalIssue;
}
