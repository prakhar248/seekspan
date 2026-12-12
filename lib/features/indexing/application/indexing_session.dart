import 'dart:async';

import 'package:flutter/foundation.dart';

import '../domain/scan_event.dart';
import '../domain/file_scanner.dart';

enum IndexPhase {
  validating,
  scanning,
  staging,
  checkingAccess,
  publishing,
  finished,
}

enum IndexOutcome {
  success,
  cancelled,
  incomplete,
  rootFailed,
  unauthorized,
  invalidScan,
  scannerFailure,
  databaseFailure,
  interrupted,
  unresolved,
  busy,
  disposed,
  missingRoot,
}

typedef IndexCounts = ({int inserted, int updated, int removed, int unchanged});

final class IndexResult {
  const IndexResult(
    this.rootId,
    this.runId,
    this.outcome, {
    this.counts,
    this.issue,
    this.publicationDuration,
  });
  final String rootId;
  final String runId;
  final IndexOutcome outcome;
  final IndexCounts? counts;
  final ScanIssue? issue;

  /// Worker time from BEGIN through COMMIT, available on a direct success reply.
  final Duration? publicationDuration;
}

final class IndexProgress {
  const IndexProgress(this.phase, this.observed, this.staged, this.elapsed);
  final IndexPhase phase;
  final ScanProgress observed;
  final int staged;
  final Duration elapsed;
}

abstract interface class IndexSession {
  String get rootId;
  String get runId;
  ValueListenable<IndexProgress> get progress;
  Future<IndexResult> get result;
  Future<IndexResult> cancel();
}

final class ActiveIndexSession implements IndexSession {
  ActiveIndexSession(this.rootId, this.runId);
  @override
  final String rootId;
  @override
  final String runId;
  final clock = Stopwatch()..start();
  final completion = Completer<IndexResult>();
  @override
  final ValueNotifier<IndexProgress> progress = ValueNotifier(
    const IndexProgress(
      IndexPhase.validating,
      ScanProgress(),
      0,
      Duration.zero,
    ),
  );
  ScanSession? scan;
  var cancelled = false;
  @override
  Future<IndexResult> get result => completion.future;
  @override
  Future<IndexResult> cancel() {
    if (!cancelled &&
        !completion.isCompleted &&
        progress.value.phase != IndexPhase.publishing) {
      cancelled = true;
      final current = scan;
      if (current != null) {
        unawaited(current.cancel().then<void>((_) {}, onError: (Object _) {}));
      }
    }
    return result;
  }

  void report(IndexPhase phase, {ScanProgress? observed, int? staged}) {
    final old = progress.value;
    progress.value = IndexProgress(
      phase,
      observed ?? old.observed,
      staged ?? old.staged,
      clock.elapsed,
    );
  }
}
