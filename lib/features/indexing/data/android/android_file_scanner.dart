import 'dart:async';

import 'package:flutter/services.dart';

import '../../domain/file_scanner.dart';
import '../../domain/scan_event.dart';
import '../../domain/scan_summary.dart';
import '../../domain/scanned_file.dart';
import 'android_storage_access.dart';

final class AndroidFileScanner implements FileScanner {
  const AndroidFileScanner({this.channel = androidSafChannel});
  final MethodChannel channel;

  @override
  ScanSession scan(String authorizedRootLocator) =>
      _Session(channel, authorizedRootLocator);
}

final class _Session implements ScanSession {
  _Session(this.channel, this.tree) {
    stream = StreamController<ScanBatch>(
      sync: true,
      onListen: () => scheduleMicrotask(_start),
      onResume: _pull,
      onCancel: () async {
        await cancel();
      },
    );
  }

  final MethodChannel channel;
  final String tree;
  late final StreamController<ScanBatch> stream;
  final done = Completer<ScanSummary>();
  var progress = const ScanProgress();
  String? id;
  bool starting = false, pulling = false, stopping = false;

  @override
  Stream<ScanBatch> get batches => stream.stream;
  @override
  Future<ScanSummary> get summary => done.future;

  Future<void> _start() async {
    if (stopping) return;
    starting = true;
    try {
      final result = await channel.invokeMethod<Object?>('start', {
        'tree': tree,
      });
      if (result is! String || result.isEmpty || result.length > 64) {
        throw const FormatException();
      }
      id = result;
    } catch (e) {
      _failure(e, startup: true);
      return;
    } finally {
      starting = false;
    }
    if (stopping) {
      await _stopNative();
    } else {
      await _pull();
    }
  }

  Future<void> _pull() async {
    if (pulling ||
        stopping ||
        done.isCompleted ||
        stream.isPaused ||
        id == null) {
      return;
    }
    pulling = true;
    try {
      final raw = await channel.invokeMethod<Object?>('next', {'id': id});
      if (stopping) return;
      final (batch, status, terminal) = _decode(raw, tree, progress);
      progress = batch.progress;
      stream.add(batch);
      if (stopping) return;
      if (status != null) {
        _finish(ScanSummary(status, progress, terminalIssue: terminal));
      }
    } catch (e) {
      if (stopping) return;
      // A decoder or transport failure can leave a live native cursor.
      try {
        await channel.invokeMethod<void>('cancel', {'id': id});
      } catch (_) {
        /* A detached engine owns native cleanup. */
      }
      _failure(e);
      return;
    } finally {
      pulling = false;
    }
    if (!done.isCompleted && !stream.isPaused) scheduleMicrotask(_pull);
  }

  @override
  Future<ScanSummary> cancel() {
    if (!done.isCompleted && !stopping) {
      stopping = true;
      if (!starting) unawaited(_stopNative());
    }
    return summary;
  }

  Future<void> _stopNative() async {
    try {
      if (id != null) await channel.invokeMethod<void>('cancel', {'id': id});
      _finish(ScanSummary(ScanStatus.cancelled, progress));
    } catch (e) {
      _failure(e);
    }
  }

  void _failure(Object error, {bool startup = false}) {
    final kind = switch (error) {
      MissingPluginException() => ScanIssueKind.unsupportedPlatform,
      PlatformException(code: 'accessDenied') => ScanIssueKind.accessDenied,
      PlatformException(code: 'invalidArgument') =>
        ScanIssueKind.unsupportedRoot,
      _ => ScanIssueKind.workerFailure,
    };
    final p = progress;
    _finish(
      ScanSummary(
        stopping
            ? ScanStatus.cancelled
            : startup
            ? ScanStatus.rootFailed
            : ScanStatus.incomplete,
        ScanProgress(
          filesDiscovered: p.filesDiscovered,
          directoriesVisited: p.directoriesVisited,
          filesSkipped: p.filesSkipped,
          directoriesSkipped: p.directoriesSkipped,
          errors: p.errors + 1,
        ),
        terminalIssue: ScanIssue(
          startup ? ScanOperation.validateRoot : ScanOperation.worker,
          kind,
        ),
      ),
    );
  }

  void _finish(ScanSummary result) {
    if (done.isCompleted) return;
    done.complete(result);
    unawaited(stream.close());
  }
}

Never _invalid() => throw const FormatException('Invalid SAF response.');

ScanIssue _issue(Object? raw) {
  if (raw is! List || raw.length != 2) _invalid();
  final operation = ScanOperation.values.asNameMap()[raw[0]] ?? _invalid();
  final kind = raw[1] == 'resourceLimit'
      ? ScanIssueKind.ioFailure
      : ScanIssueKind.values.asNameMap()[raw[1]] ?? _invalid();
  return ScanIssue(operation, kind);
}

(ScanBatch, ScanStatus?, ScanIssue?) _decode(
  Object? raw,
  String tree,
  ScanProgress previous,
) {
  if (raw is! Map) _invalid();
  final rows = raw['files'], issues = raw['issues'], p = raw['progress'];
  if (rows is! List ||
      issues is! List ||
      rows.length + issues.length > 32 ||
      p is! List ||
      p.length != 5 ||
      !p.every((n) => n is int && n >= 0)) {
    _invalid();
  }
  final counts = p.cast<int>();
  final terminal = raw['terminal'] == null ? null : _issue(raw['terminal']);
  if (counts[0] != previous.filesDiscovered + rows.length ||
      counts[1] < previous.directoriesVisited ||
      counts[2] < previous.filesSkipped ||
      counts[3] < previous.directoriesSkipped ||
      counts[4] !=
          previous.errors + issues.length + (terminal == null ? 0 : 1)) {
    _invalid();
  }
  final status = raw['status'] == null
      ? null
      : ScanStatus.values.asNameMap()[raw['status']] ?? _invalid();
  if (status == ScanStatus.complete && (counts[4] != 0 || counts[1] == 0) ||
      status == ScanStatus.incomplete && counts[4] == 0 ||
      status == ScanStatus.rootFailed && terminal == null ||
      terminal != null && status == null) {
    _invalid();
  }
  final progress = ScanProgress(
    filesDiscovered: counts[0],
    directoriesVisited: counts[1],
    filesSkipped: counts[2],
    directoriesSkipped: counts[3],
    errors: counts[4],
  );
  return (
    ScanBatch(
      files: rows.map((r) => _file(r, tree)),
      issues: issues.map(_issue),
      progress: progress,
    ),
    status,
    terminal,
  );
}

ScannedFile _file(Object? row, String tree) {
  if (row is! Map) _invalid();
  final name = row['name'],
      locator = row['uri'],
      path = row['path'],
      mime = row['mime'];
  final size = row['size'], modified = row['modified'];
  if (name is! String ||
      name.isEmpty ||
      name.length > 1024 ||
      locator is! String ||
      locator.length > 100000 ||
      !isSafTree(tree) ||
      path != null && (path is! String || path.length > 4096) ||
      mime != null && (mime is! String || mime.length > 255) ||
      size != null && (size is! int || size < 0) ||
      modified != null && (modified is! int || modified <= 0)) {
    _invalid();
  }
  final root = Uri.parse(tree), uri = Uri.tryParse(locator);
  if (uri == null ||
      uri.scheme != root.scheme ||
      uri.authority != root.authority ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.pathSegments.length != 4 ||
      uri.pathSegments.first != 'tree' ||
      uri.pathSegments[1] != root.pathSegments[1] ||
      uri.pathSegments[2] != 'document' ||
      uri.pathSegments[3].isEmpty) {
    _invalid();
  }
  return ScannedFile(
    name: name,
    extension: scanFileExtension(name),
    locator: locator,
    relativePath: path as String?,
    mimeType: mime as String?,
    sizeBytes: size as int?,
    modifiedAtEpochMs: modified as int?,
  );
}
