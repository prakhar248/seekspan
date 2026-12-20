import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../../domain/scan_event.dart';

part 'windows_scan_bindings.dart';
part 'windows_transfer.dart';

const _directory = 0x10;
// DEVICE, REPARSE_POINT, OFFLINE, RECALL_ON_OPEN, RECALL_ON_DATA_ACCESS.
const _excludedAttributes = 0x40 | 0x400 | 0x1000 | 0x40000 | 0x400000;
const _readAttributes = 0x80;
const _listDirectory = 0x1;
const _shareReadWrite = 0x3;
const _shareDelete = 0x4;

final _drivePath = RegExp(r'^[A-Za-z]:\\');
final _invalidName = RegExp(r'[\x00-\x1f\\/:*?"<>|]');
final _diskVolume = RegExp(
  r'^\\Device\\HarddiskVolume[0-9]+$',
  caseSensitive: false,
);

bool _isWindowsChildName(String name) =>
    name.isNotEmpty &&
    name.length <= 255 &&
    name != '.' &&
    name != '..' &&
    !_invalidName.hasMatch(name);

typedef WindowsFileId = ({int volume, int index});

final class WindowsScanFailure implements Exception {
  const WindowsScanFailure(this.kind);

  final ScanIssueKind kind;
}

final class WindowsFileInfo {
  const WindowsFileInfo(
    this.id,
    this.attributes,
    this.links,
    this.size,
    this.modifiedAtEpochMs,
    this.creation,
    this.writeTime,
  );

  final WindowsFileId id;
  final int attributes;
  final int links, creation, writeTime;

  String evidence(WindowsFileId root) =>
      '${root.volume}:${root.index}:${id.volume}:${id.index}:$creation:$writeTime';
  final int? size;
  final int? modifiedAtEpochMs;

  bool get isDirectory => attributes & _directory != 0;
  bool get excluded => attributes & _excludedAttributes != 0;
}

final class WindowsDirectoryEntry {
  const WindowsDirectoryEntry(this.name, this.index, this.attributes);

  final String name;
  final int index;
  final int attributes;

  bool get isDirectory => attributes & _directory != 0;
  bool get excluded => attributes & _excludedAttributes != 0;
}

/// One scanner isolate owns these bindings, handles and reusable scratch space.
final class WindowsScanFileSystem {
  factory WindowsScanFileSystem(Arena arena) {
    final api = _WindowsApi(arena);
    // Resolve close before acquiring the first native handle.
    return WindowsScanFileSystem._(arena, api, api.closeHandle);
  }

  WindowsScanFileSystem._(this._arena, this._api, this._closeHandle);

  final Arena _arena;
  final _WindowsApi _api;
  final int Function(int) _closeHandle;
  late final _childName = _arena<Uint16>(256);
  late final _unicodeString = _arena<_UnicodeString>();
  late final _objectAttributes = _arena<_ObjectAttributes>();
  late final _ioStatus = _arena<_IoStatusBlock>();
  late final _result = _arena<IntPtr>();
  late final _fileInfo = _arena<_ByHandleFileInformation>();
  late final _pathBuffer = _arena<Uint16>(32768).cast<Utf16>();

  /// Open from the physical volume, then resolve one name at a time. [guards]
  /// owns the handles used to anchor the walk and releases them at cleanup.
  int openDirectoryPath(
    String path,
    List<int> guards, {
    required bool enumerate,
    Set<WindowsFileId> excludedIds = const {},
  }) {
    final windowsPath = path.replaceAll('/', '\\');
    if (!_drivePath.hasMatch(windowsPath)) {
      throw const WindowsScanFailure(ScanIssueKind.unsupportedRoot);
    }
    final tail = windowsPath.substring(3);
    final components =
        (tail.endsWith('\\') ? tail.substring(0, tail.length - 1) : tail).split(
          '\\',
        );
    if (components.any(
      (name) =>
          !_isWindowsChildName(name) ||
          name.endsWith('.') ||
          name.endsWith(' '),
    )) {
      throw const WindowsScanFailure(ScanIssueKind.unsupportedRoot);
    }

    final drive = windowsPath.substring(0, 2).toNativeUtf16(allocator: _arena);
    // Resolve GetLastError before any failing Win32 call. The initial symbol
    // lookup itself can clobber the thread-local error value.
    final lastError = _api.lastError;
    if (_api.queryDosDevice(drive, _pathBuffer, 32768) == 0) {
      throw WindowsScanFailure(_errorKind(lastError()));
    }
    final volume = _pathBuffer.toDartString();
    // Reject redirectors, SUBST mappings and other DOS devices before opening.
    if (!_diskVolume.hasMatch(volume)) {
      throw const WindowsScanFailure(ScanIssueKind.unsupportedRoot);
    }
    // Anchor the lookup to the checked volume even if its drive letter changes.
    final volumePath = ('\\\\?\\GLOBALROOT$volume\\').toNativeUtf16(
      allocator: _arena,
    );
    final volumeHandle = _api.createFile(
      volumePath,
      _readAttributes,
      _shareReadWrite,
      nullptr,
      3,
      0x02000000 | 0x00200000 | 0x00100000,
      0,
    ); // BACKUP_SEMANTICS | OPEN_REPARSE_POINT | OPEN_NO_RECALL.
    if (volumeHandle == -1) {
      throw WindowsScanFailure(_errorKind(lastError()));
    }
    guards.add(volumeHandle);
    if (_api.volumeInformation(
          volumeHandle,
          nullptr,
          0,
          nullptr,
          nullptr,
          nullptr,
          _pathBuffer,
          32768,
        ) ==
        0) {
      throw WindowsScanFailure(_errorKind(lastError()));
    }
    if (_pathBuffer.toDartString() != 'NTFS') {
      throw const WindowsScanFailure(ScanIssueKind.unsupportedRoot);
    }

    var parent = volumeHandle;
    for (var index = 0; index < components.length; index++) {
      final name = components[index];
      final last = index == components.length - 1;
      // Inspect first so an authorized root that is a file is recognized even
      // if its ACL would deny FILE_LIST_DIRECTORY (the file's read-data bit).
      final child = openChild(
        parent,
        name,
        directory: false,
        guard: true,
        ignoreCase: true,
      );
      guards.add(child);
      final info = information(child);
      if (info.excluded) {
        throw const WindowsScanFailure(ScanIssueKind.unsafeEntry);
      }
      if (!info.isDirectory) {
        throw const WindowsScanFailure(ScanIssueKind.notDirectory);
      }
      if (excludedIds.contains(info.id)) {
        throw const WindowsScanFailure(ScanIssueKind.privateStorage);
      }
      if (last && enumerate) {
        final listing = openChild(
          parent,
          name,
          directory: true,
          ignoreCase: true,
        );
        guards.add(listing);
        final listingInfo = information(listing);
        if (listingInfo.excluded ||
            listingInfo.id != info.id ||
            !listingInfo.isDirectory) {
          throw const WindowsScanFailure(ScanIssueKind.changed);
        }
        return listing;
      }
      parent = child;
    }
    return parent;
  }

  String locatorFor(int handle) {
    // A normalized, verbatim volume-GUID path preserves long names and names
    // ending in dots and is independent of drive letters and short aliases.
    final lastError = _api.lastError;
    final length = _api.finalPath(handle, _pathBuffer, 32768, 1);
    if (length == 0) throw WindowsScanFailure(_errorKind(lastError()));
    if (length >= 32768) {
      throw const WindowsScanFailure(ScanIssueKind.unsupportedRoot);
    }
    return _pathBuffer.toDartString(length: length);
  }

  int openChild(
    int parent,
    String name, {
    required bool directory,
    bool guard = false,
    bool read = false,
    bool ignoreCase = false,
  }) {
    // Check both relative-path safety and the fixed UTF-16 buffer bound at
    // the FFI boundary, irrespective of the caller's checks.
    if (!_isWindowsChildName(name)) {
      throw const WindowsScanFailure(ScanIssueKind.unsafeEntry);
    }
    final units = name.codeUnits;
    _childName.asTypedList(units.length).setAll(0, units);
    _unicodeString.ref
      ..length = units.length * 2
      ..maximumLength = units.length * 2
      ..buffer = _childName;
    _objectAttributes.ref
      ..length = sizeOf<_ObjectAttributes>()
      ..rootDirectory = parent
      ..objectName = _unicodeString
      ..attributes = ignoreCase ? 0x40 : 0; // OBJ_CASE_INSENSITIVE
    final status = _api.openFile(
      _result,
      _readAttributes | 0x100000 | (directory || read ? _listDirectory : 0),
      _objectAttributes,
      _ioStatus,
      read ? 1 : _shareReadWrite | (directory || guard ? 0 : _shareDelete),
      // OPEN_REPARSE_POINT | OPEN_NO_RECALL | SYNCHRONOUS_IO_NONALERT.
      // DIRECTORY_FILE is incompatible with OPEN_NO_RECALL. The caller checks
      // type and identity on the same handle before it attempts enumeration.
      0x00200000 | 0x00400000 | 0x20 | (read ? 0x40 : 0),
    );
    if (status < 0) {
      throw WindowsScanFailure(_errorKind(_api.errorFromStatus(status)));
    }
    return _result.value;
  }

  WindowsFileInfo information(int handle) {
    final lastError = _api.lastError;
    if (_api.fileInformation(handle, _fileInfo) == 0) {
      throw WindowsScanFailure(_errorKind(lastError()));
    }
    final data = _fileInfo.ref;
    final ticks = _combine(data.writeHigh, data.writeLow);
    final size = _combine(data.sizeHigh, data.sizeLow);
    return WindowsFileInfo(
      (
        volume: data.volumeSerial,
        index: _combine(data.indexHigh, data.indexLow),
      ),
      data.attributes,
      data.links,
      size < 0 ? null : size,
      ticks <= 0 ? null : ticks ~/ 10000 - 11644473600000,
      _combine(data.creationHigh, data.creationLow),
      ticks,
    );
  }

  bool close(int handle) => _closeHandle(handle) != 0;

  static int _combine(int high, int low) => (high << 32) | low;
}

/// NtQueryDirectoryFile(FileIdBothDirectoryInformation) maintains its cursor
/// on the directory handle. One fixed-size native page is retained per level.
final class WindowsDirectoryCursor {
  WindowsDirectoryCursor(this.fileSystem, this.handle, this.name);

  static const _bufferSize = 8192;
  static const _nameOffset = 104;
  final WindowsScanFileSystem fileSystem;
  final int handle;
  final String name;
  Pointer<Uint8>? _buffer;
  late final _data = ByteData.sublistView(_buffer!.asTypedList(_bufferSize));
  int? _offset;
  var _validBytes = 0;

  WindowsDirectoryEntry? next() {
    // The cursor owns the handle before allocating its aligned native page.
    final buffer = _buffer ??= calloc<Uint64>(_bufferSize ~/ 8).cast();
    if (_offset == null) {
      final status = fileSystem._api.queryDirectory(
        handle,
        0,
        nullptr,
        nullptr,
        fileSystem._ioStatus,
        buffer,
        _bufferSize,
        37,
        0,
        nullptr,
        0, // FileIdBothDirectoryInformation, multiple entries.
      );
      if (status.toUnsigned(32) == 0x80000006) {
        return null; // STATUS_NO_MORE_FILES
      }
      if (status < 0) {
        throw WindowsScanFailure(
          _errorKind(fileSystem._api.errorFromStatus(status)),
        );
      }
      _validBytes = fileSystem._ioStatus.ref.information;
      if (_validBytes < _nameOffset || _validBytes > _bufferSize) {
        throw const WindowsScanFailure(ScanIssueKind.ioFailure);
      }
      _offset = 0;
    }
    final offset = _offset!;
    final nextOffset = _data.getUint32(offset, Endian.little);
    final nameBytes = _data.getUint32(offset + 60, Endian.little);
    final entrySize = _nameOffset + nameBytes;
    if (nameBytes.isOdd ||
        nameBytes == 0 ||
        offset + entrySize > _validBytes ||
        (nextOffset != 0 &&
            (nextOffset < entrySize ||
                nextOffset % 8 != 0 ||
                offset + nextOffset + _nameOffset > _validBytes))) {
      throw const WindowsScanFailure(ScanIssueKind.ioFailure);
    }
    _offset = nextOffset == 0 ? null : offset + nextOffset;
    final name = (buffer + offset + _nameOffset).cast<Utf16>().toDartString(
      length: nameBytes ~/ 2,
    );
    return WindowsDirectoryEntry(
      name,
      _data.getInt64(offset + 96, Endian.little),
      _data.getUint32(offset + 56, Endian.little),
    );
  }

  bool close() {
    final buffer = _buffer;
    if (buffer != null) calloc.free(buffer);
    return fileSystem.close(handle);
  }
}

ScanIssueKind _errorKind(int code) => switch (code) {
  2 || 3 || 303 => ScanIssueKind.disappeared,
  5 || 32 || 33 || 65 => ScanIssueKind.accessDenied,
  267 => ScanIssueKind.notDirectory,
  1920 || 1921 || 4390 || 4392 || 4393 || 4394 => ScanIssueKind.unsafeEntry,
  _ => ScanIssueKind.ioFailure,
};
