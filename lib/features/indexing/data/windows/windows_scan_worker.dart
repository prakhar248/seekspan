part of 'windows_file_scanner.dart';

Future<void> _runWindowsScan(
  ({SendPort reply, String root, List<String> privatePaths}) request,
) async {
  final commands = ReceivePort();
  final arena = Arena();
  _WindowsTraversal? traversal;
  ScanSummary? result;
  try {
    request.reply.send(commands.sendPort);
    await for (final command in commands) {
      if (command == false) {
        result = ScanSummary(
          ScanStatus.cancelled,
          traversal?.progress ?? const ScanProgress(),
        );
        break;
      }
      traversal ??= _WindowsTraversal(WindowsScanFileSystem(arena));
      if (!traversal.started) {
        traversal.start(request.root, request.privatePaths);
      }
      if (traversal.isDone) {
        result = ScanSummary(
          traversal.errors == 0 ? ScanStatus.complete : ScanStatus.incomplete,
          traversal.progress,
        );
        break;
      }
      request.reply.send(traversal.advance());
    }
  } on WindowsScanFailure catch (failure) {
    result = ScanSummary(
      ScanStatus.rootFailed,
      traversal!.addError(),
      terminalIssue: ScanIssue(ScanOperation.validateRoot, failure.kind),
    );
  } catch (_) {
    result = ScanSummary(
      ScanStatus.incomplete,
      traversal?.addError() ?? const ScanProgress(errors: 1),
      terminalIssue: const ScanIssue(
        ScanOperation.worker,
        ScanIssueKind.workerFailure,
      ),
    );
  } finally {
    commands.close();
    try {
      if (traversal?.close() == false) {
        result = ScanSummary(
          result?.status == ScanStatus.cancelled
              ? ScanStatus.cancelled
              : ScanStatus.incomplete,
          traversal!.addError(),
          terminalIssue: const ScanIssue(
            ScanOperation.worker,
            ScanIssueKind.ioFailure,
          ),
        );
      }
    } finally {
      arena.releaseAll();
    }
  }
  // Send the terminal reply only once all native resources have been released.
  Isolate.exit(request.reply, result);
}

final class _WindowsTraversal {
  _WindowsTraversal(this._fs);

  /// Bounds both output and work between cancellation/demand messages, even in
  /// a tree consisting entirely of directories or skipped entries.
  static const _stepsPerBatch = 32;
  final WindowsScanFileSystem _fs;
  final _guards = <int>[];
  final _stack = <WindowsDirectoryCursor>[];
  final _privateIds = <WindowsFileId>{};
  late String _rootLocator;
  late int _volume;
  late WindowsFileId _rootId;
  var _files = 0;
  var _directories = 0;
  var _filesSkipped = 0;
  var _directoriesSkipped = 0;
  var errors = 0;
  var started = false;

  bool get isDone => _stack.isEmpty;

  ScanProgress get progress => ScanProgress(
    filesDiscovered: _files,
    directoriesVisited: _directories,
    filesSkipped: _filesSkipped,
    directoriesSkipped: _directoriesSkipped,
    errors: errors,
  );

  ScanProgress addError() {
    errors++;
    return progress;
  }

  void start(String root, List<String> privatePaths) {
    for (final path in privatePaths) {
      try {
        final handle = _fs.openDirectoryPath(path, _guards, enumerate: false);
        _privateIds.add(_fs.information(handle).id);
      } on WindowsScanFailure {
        throw const WindowsScanFailure(ScanIssueKind.privateStorageUnavailable);
      }
    }
    final handle = _fs.openDirectoryPath(
      root,
      _guards,
      enumerate: true,
      excludedIds: _privateIds,
    );
    _rootId = _fs.information(handle).id;
    _volume = _rootId.volume;
    _rootLocator = _fs.locatorFor(handle);
    _stack.add(WindowsDirectoryCursor(_fs, handle, ''));
    _guards.removeLast(); // The cursor now owns the listing handle.
    started = true;
    _directories++;
  }

  ScanBatch advance() {
    final files = <ScannedFile>[];
    final issues = <ScanIssue>[];
    for (var step = 0; step < _stepsPerBatch && !isDone; step++) {
      final cursor = _stack.last;
      WindowsDirectoryEntry? entry;
      try {
        entry = cursor.next();
      } on WindowsScanFailure catch (failure) {
        if (_stack.length == 1 && !_readRootEntry) rethrow;
        errors++;
        issues.add(ScanIssue(ScanOperation.enumerateDirectory, failure.kind));
      }
      if (entry == null) {
        if (!_stack.removeLast().close()) {
          errors++;
          issues.add(
            const ScanIssue(
              ScanOperation.enumerateDirectory,
              ScanIssueKind.ioFailure,
            ),
          );
        }
        continue;
      }
      if (_stack.length == 1) _readRootEntry = true;
      if (entry.name == '.' || entry.name == '..') continue;

      var opened = false;
      try {
        opened = _inspect(cursor.handle, entry, files);
      } on WindowsScanFailure catch (failure) {
        errors++;
        issues.add(ScanIssue(ScanOperation.inspectEntry, failure.kind));
      }
      if (!opened) {
        if (entry.isDirectory) {
          _directoriesSkipped++;
        } else {
          _filesSkipped++;
        }
      }
    }
    return ScanBatch(files: files, issues: issues, progress: progress);
  }

  var _readRootEntry = false;

  bool _inspect(
    int parent,
    WindowsDirectoryEntry entry,
    List<ScannedFile> files,
  ) {
    if (entry.excluded ||
        _privateIds.contains((volume: _volume, index: entry.index))) {
      return false;
    }
    final name = entry.name;
    final handle = _fs.openChild(parent, name, directory: entry.isDirectory);
    var ownsHandle = true;
    late final WindowsFileInfo info;
    try {
      info = _fs.information(handle);
      if (info.excluded ||
          info.id != (volume: _volume, index: entry.index) ||
          info.isDirectory != entry.isDirectory) {
        throw const WindowsScanFailure(ScanIssueKind.changed);
      }
      if (entry.isDirectory) {
        _stack.add(WindowsDirectoryCursor(_fs, handle, name));
        ownsHandle = false;
        _directories++;
        return true;
      }
    } finally {
      if (ownsHandle && !_fs.close(handle)) {
        throw const WindowsScanFailure(ScanIssueKind.ioFailure);
      }
    }
    // A second link could expose a file in an excluded directory.
    if (info.links != 1) return false;
    final components = [..._stack.skip(1).map((cursor) => cursor.name), name];
    final extension = scanFileExtension(name);
    files.add(
      ScannedFile(
        name: name,
        extension: extension,
        locator: '$_rootLocator\\${components.join('\\')}',
        relativePath: components.join('/'),
        sizeBytes: info.size,
        objectEvidence: info.evidence(_rootId),
        modifiedAtEpochMs: info.modifiedAtEpochMs,
        mimeType: _mimeByExtension[extension],
      ),
    );
    _files++;
    return true;
  }

  bool close() {
    var success = true;
    for (final cursor in _stack.reversed) {
      if (!cursor.close()) success = false;
    }
    for (final handle in _guards.reversed) {
      if (!_fs.close(handle)) success = false;
    }
    return success;
  }
}

// Filename hints for common formats. Unknown formats stay unknown and no
// registry lookup, MIME sniffing, file-content access or package is needed.
const _mimeByExtension = {
  'csv': 'text/csv',
  'gif': 'image/gif',
  'htm': 'text/html',
  'html': 'text/html',
  'jpeg': 'image/jpeg',
  'jpg': 'image/jpeg',
  'json': 'application/json',
  'md': 'text/markdown',
  'mp3': 'audio/mpeg',
  'mp4': 'video/mp4',
  'pdf': 'application/pdf',
  'png': 'image/png',
  'svg': 'image/svg+xml',
  'txt': 'text/plain',
  'wav': 'audio/wav',
  'webp': 'image/webp',
  'xml': 'application/xml',
  'zip': 'application/zip',
};
