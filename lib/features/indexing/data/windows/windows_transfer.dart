part of 'windows_scan_file_system.dart';

/// One synchronous NTFS session, confined to its own I/O isolate. The arena
/// outlives every call and is released only after all handles are closed.
final class WindowsTransfer {
  WindowsTransfer(this._arena) : _fs = WindowsScanFileSystem(_arena);
  final Arena _arena;
  final WindowsScanFileSystem _fs;
  final _guards = <int>[];
  final _excluded = <WindowsFileId>{};
  late final _buffer = _arena<Uint8>(65536);
  late final _count = _arena<Uint32>();
  late final int _parent, _file;
  late final WindowsFileId _root;
  late final String _expected, _locator;
  late final int _size, _modified;
  bool _temporary = false;

  void _require(bool ok) {
    if (!ok) throw const WindowsScanFailure(ScanIssueKind.changed);
  }

  void _anchor(String path, List<String> privatePaths) {
    _require(privatePaths.isNotEmpty && sizeOf<IntPtr>() == 8);
    for (final p in privatePaths) {
      final dir = _fs.openDirectoryPath(p, _guards, enumerate: false);
      _excluded.add(_fs.information(dir).id);
    }
    _parent = _fs.openDirectoryPath(
      path,
      _guards,
      enumerate: true,
      excludedIds: _excluded,
    );
    _root = _fs.information(_parent).id;
  }

  void openSource(Map<String, Object?> row, List<String> privatePaths) {
    _anchor(row['tree'] as String, privatePaths);
    _expected = row['object_evidence'] as String;
    _locator = row['locator'] as String;
    _size = row['size_bytes'] as int;
    _modified = row['modified_at'] as int;
    final path = (row['relative_path'] as String).split('/');
    _require(
      path.length <= 256 &&
          path.last == row['name'] &&
          _locator == '${_fs.locatorFor(_parent)}\\${path.join('\\')}',
    );
    var dir = _parent;
    for (final (index, component) in path.indexed) {
      // Inspect attributes without requesting file data. Pin each directory
      // and the leaf against rename until the final checked read is over.
      final child = _fs.openChild(
        dir,
        component,
        directory: false,
        guard: true,
      );
      _guards.add(child);
      final info = _fs.information(child);
      _require(
        info.isDirectory == (index < path.length - 1) &&
            !info.excluded &&
            !_excluded.contains(info.id) &&
            info.id.volume == _root.volume,
      );
      dir = child;
    }
    _validate(dir);
    final parent = path.length == 1 ? _parent : _guards[_guards.length - 2];
    _file = _fs.openChild(parent, path.last, directory: false, read: true);
    _guards.add(_file);
    _validate(_file);
  }

  void _validate(int handle) {
    final info = _fs.information(handle);
    _require(
      !info.isDirectory &&
          !info.excluded &&
          info.links == 1 &&
          info.evidence(_root) == _expected &&
          info.size == _size &&
          info.modifiedAtEpochMs == _modified &&
          _fs.locatorFor(handle) == _locator,
    );
  }

  Uint8List read(int n) {
    _require(n > 0 && n <= 65536);
    _require(
      _fs._api.read(_file, _buffer, n, _count, nullptr) != 0 &&
          _count.value <= n,
    );
    return _buffer.asTypedList(_count.value);
  }

  void finishRead() {
    _require(read(1).isEmpty);
    _validate(_file);
  }

  void create(String folder, String token, List<String> privatePaths) {
    _anchor(folder, privatePaths);
    _require(RegExp(r'^[a-f0-9-]{36}$').hasMatch(token));
    final name = '.seekspan-$token.part';
    final unicode = _arena<_UnicodeString>();
    unicode.ref
      ..length = name.length * 2
      ..maximumLength = name.length * 2
      ..buffer = name.toNativeUtf16(allocator: _arena).cast();
    final attrs = _arena<_ObjectAttributes>();
    attrs.ref
      ..length = sizeOf<_ObjectAttributes>()
      ..rootDirectory = _parent
      ..objectName = unicode
      ..attributes = 0x40;
    // DELETE | SYNCHRONIZE | GENERIC_WRITE, no sharing, FILE_CREATE only.
    // FILE_NON_DIRECTORY_FILE | FILE_SYNCHRONOUS_IO_NONALERT | OPEN_REPARSE_POINT.
    _require(
      _fs._api.createRelative(
            _fs._result,
            0x40110000,
            attrs,
            _fs._ioStatus,
            nullptr,
            0x80,
            0,
            2,
            0x200060,
            nullptr,
            0,
          ) >=
          0,
    );
    _file = _fs._result.value;
    _guards.add(_file);
    _temporary = true;
    _disposition(true);
  }

  void _disposition(bool delete) {
    final flag = _arena<Uint8>()..value = delete ? 1 : 0;
    _require(_fs._api.setInfo(_file, _fs._ioStatus, flag.cast(), 1, 13) >= 0);
  }

  void write(Uint8List bytes) {
    _require(_temporary && bytes.length <= 65536);
    _buffer.asTypedList(bytes.length).setAll(0, bytes);
    _require(
      _fs._api.write(_file, _buffer, bytes.length, _count, nullptr) != 0 &&
          _count.value == bytes.length,
    );
  }

  void publish(String name) {
    _require(
      _temporary && _isWindowsChildName(name) && _fs._api.flush(_file) != 0,
    );
    // FILE_RENAME_INFORMATION on x64. Zeroed ReplaceIfExists, aligned HANDLE,
    // ULONG byte count, then one relative UTF-16 component at offset 20.
    final length = name.length * 2;
    final data = _arena<Uint64>((24 + length + 7) ~/ 8).cast<Uint8>();
    (data + 8).cast<IntPtr>().value = _parent;
    (data + 16).cast<Uint32>().value = length;
    (data + 20)
        .cast<Uint16>()
        .asTypedList(name.length)
        .setAll(0, name.codeUnits);
    _disposition(false);
    _require(
      _fs._api.setInfo(_file, _fs._ioStatus, data.cast(), 24 + length, 10) >= 0,
    );
    _temporary = false;
  }

  void close() {
    var closed = true;
    try {
      if (_temporary) _disposition(true);
    } finally {
      for (final h in _guards.reversed) {
        if (!_fs.close(h)) closed = false;
      }
    }
    _require(closed);
  }
}
