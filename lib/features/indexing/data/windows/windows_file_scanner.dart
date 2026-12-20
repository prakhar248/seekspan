import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../../domain/file_scanner.dart';
import '../../domain/scan_event.dart';
import '../../domain/scan_summary.dart';
import '../../domain/scanned_file.dart';
import 'windows_scan_storage_stub.dart'
    if (dart.library.ui) 'windows_scan_storage_flutter.dart';
import 'windows_scan_file_system.dart';

part 'windows_scan_worker.dart';

/// Scans one already-authorized local NTFS directory per session.
final class WindowsFileScanner implements FileScanner {
  WindowsFileScanner._(Iterable<String> privatePaths)
    : _privatePaths = List.unmodifiable(privatePaths);

  /// Use this factory for the application. It always excludes the standard
  /// application-support and cache directories. Register every other directory
  /// holding Seekspan-private files in [additionalPrivatePaths].
  static Future<WindowsFileScanner> forApplication({
    Iterable<String> additionalPrivatePaths = const [],
  }) async {
    if (!Platform.isWindows) {
      throw UnsupportedError('Windows application storage requires Windows.');
    }
    final additional = List<String>.of(additionalPrivatePaths);
    final List<String> standard;
    try {
      standard = await resolveWindowsApplicationPrivatePaths();
    } on Exception {
      throw StateError('Seekspan could not resolve its private storage.');
    }
    return WindowsFileScanner._([...standard, ...additional]);
  }

  /// Use only for a disposable test or benchmark tree with fixture storage.
  factory WindowsFileScanner.forSyntheticFixture({
    required String fixturePrivatePath,
    Iterable<String> additionalPrivatePaths = const [],
  }) => WindowsFileScanner._([fixturePrivatePath, ...additionalPrivatePaths]);

  /// Reopen the selected root with the traversal's native access and exclusion
  /// checks. No directory entries are enumerated.
  Future<bool> canOpenRoot(String locator) {
    final paths = _privatePaths;
    return Isolate.run(() => _checkRoot(locator, paths));
  }

  static bool _checkRoot(String locator, List<String> paths) {
    final arena = Arena();
    try {
      final traversal = _WindowsTraversal(WindowsScanFileSystem(arena));
      var opened = false;
      try {
        traversal.start(locator, paths);
        opened = true;
      } on WindowsScanFailure {
        opened = false;
      } finally {
        if (!traversal.close()) opened = false;
      }
      return opened;
    } finally {
      arena.releaseAll();
    }
  }

  final List<String> _privatePaths;
  List<String> get privatePaths => _privatePaths;

  @override
  ScanSession scan(String authorizedRootLocator) =>
      _WindowsScanSession(authorizedRootLocator, _privatePaths);
}

final class _WindowsScanSession implements ScanSession {
  _WindowsScanSession(this._root, this._privatePaths) {
    _batches = StreamController(
      sync: true,
      onListen: () => scheduleMicrotask(_start),
      onResume: _requestBatch,
      onCancel: () async {
        await cancel();
      },
    );
  }

  final String _root;
  final List<String> _privatePaths;
  List<String> get privatePaths => _privatePaths;
  late final StreamController<ScanBatch> _batches;
  final _summary = Completer<ScanSummary>();
  ReceivePort? _messages;
  SendPort? _commands;
  ScanBatch? _pendingBatch;
  var _progress = const ScanProgress();
  var _inFlight = false;
  var _cancelled = false;

  @override
  Stream<ScanBatch> get batches => _batches.stream;

  @override
  Future<ScanSummary> get summary => _summary.future;

  @override
  Future<ScanSummary> cancel() {
    if (!_summary.isCompleted && !_cancelled) {
      _cancelled = true;
      _pendingBatch = null;
      _commands?.send(false);
      if (_messages == null) {
        _finish(ScanSummary(ScanStatus.cancelled, _progress));
      }
    }
    return summary;
  }

  Future<void> _start() async {
    if (_summary.isCompleted) return;
    if (!Platform.isWindows) {
      _finish(
        const ScanSummary(
          ScanStatus.rootFailed,
          ScanProgress(errors: 1),
          terminalIssue: ScanIssue(
            ScanOperation.validateRoot,
            ScanIssueKind.unsupportedPlatform,
          ),
        ),
      );
      return;
    }

    final messages = _messages = ReceivePort();
    messages.listen(_receive);
    try {
      await Isolate.spawn(
        _runWindowsScan,
        (reply: messages.sendPort, root: _root, privatePaths: _privatePaths),
        onError: messages.sendPort,
        onExit: messages.sendPort,
        debugName: 'seekspan-windows-scan',
      );
    } catch (_) {
      _workerStopped();
    }
  }

  void _receive(dynamic message) {
    switch (message) {
      case final SendPort commands:
        _commands = commands;
        if (_cancelled) {
          commands.send(false);
        } else {
          _requestBatch();
        }
      case final ScanBatch batch:
        _inFlight = false;
        _progress = batch.progress;
        if (!_cancelled) {
          _pendingBatch = batch;
          _requestBatch();
        }
      case final ScanSummary result:
        _finish(
          _cancelled
              ? ScanSummary(
                  ScanStatus.cancelled,
                  result.progress,
                  terminalIssue: result.terminalIssue,
                )
              : result,
        );
      case null:
        // Even for an uncaught isolate error, wait for exit. Never expose its
        // raw error or stack trace, which might contain private data.
        _workerStopped();
    }
  }

  void _requestBatch() {
    if (!_canRequest) return;
    final batch = _pendingBatch;
    _pendingBatch = null;
    if (batch != null) _batches.add(batch);
    if (_canRequest && _commands != null) {
      _inFlight = true;
      _commands!.send(true);
    }
  }

  bool get _canRequest =>
      !_cancelled && !_summary.isCompleted && !_batches.isPaused && !_inFlight;

  void _workerStopped() => _finish(
    ScanSummary(
      _cancelled ? ScanStatus.cancelled : ScanStatus.incomplete,
      ScanProgress(
        filesDiscovered: _progress.filesDiscovered,
        directoriesVisited: _progress.directoriesVisited,
        filesSkipped: _progress.filesSkipped,
        directoriesSkipped: _progress.directoriesSkipped,
        errors: _progress.errors + 1,
      ),
      terminalIssue: const ScanIssue(
        ScanOperation.worker,
        ScanIssueKind.workerFailure,
      ),
    ),
  );

  void _finish(ScanSummary result) {
    if (_summary.isCompleted) return;
    _messages?.close();
    _summary.complete(result);
    // Stream completion may wait for a paused listener. Resource cleanup and
    // the summary are independent of whether that listener resumes.
    unawaited(_batches.close());
  }
}
