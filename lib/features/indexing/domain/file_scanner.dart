import 'scan_event.dart';
import 'scan_summary.dart';

abstract interface class FileScanner {
  /// Scan one root the caller has already authorized. The adapter interprets
  /// [authorizedRootLocator], which can be a path or a provider reference.
  ScanSession scan(String authorizedRootLocator);
}

abstract interface class ScanSession {
  /// Single subscription. Work starts on listen and slows when paused.
  Stream<ScanBatch> get batches;

  /// Settles after worker cleanup. Listen to [batches] or call [cancel] first.
  Future<ScanSummary> get summary;

  /// Stops traversal independently of whether the subscription is paused.
  /// Cancelling the subscription also cancels traversal.
  Future<ScanSummary> cancel();
}
