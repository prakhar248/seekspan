import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'credential_store.dart';

final class _Blob extends Struct {
  @Uint32()
  external int size;
  external Pointer<Uint8> data;
}

// Both calls use null for the optional description (input/output).
typedef _CryptNative = Int32 Function(
  Pointer<_Blob>,
  Pointer<Void>,
  Pointer<_Blob>,
  Pointer<Void>,
  Pointer<Void>,
  Uint32,
  Pointer<_Blob>,
);
typedef _CryptDart = int Function(
  Pointer<_Blob>,
  Pointer<Void>,
  Pointer<_Blob>,
  Pointer<Void>,
  Pointer<Void>,
  int,
  Pointer<_Blob>,
);

Uint8List _dpapi(Uint8List input, bool seal, bool fixture) => using((arena) {
  final crypt = DynamicLibrary.open('crypt32.dll')
      .lookupFunction<_CryptNative, _CryptDart>(
        seal ? 'CryptProtectData' : 'CryptUnprotectData',
      );
  final free = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)
      >('LocalFree');
  Pointer<_Blob> blob(List<int> bytes) {
    final b = arena<_Blob>();
    b.ref.size = bytes.length;
    b.ref.data = arena<Uint8>(bytes.length);
    b.ref.data.asTypedList(bytes.length).setAll(0, bytes);
    return b;
  }

  final source = blob(input);
  final purpose = blob(
    (fixture ? 'seekspan.fixture.v1' : 'seekspan.installation.v1').codeUnits,
  );
  final result = arena<_Blob>();
  try {
    // CRYPTPROTECT_UI_FORBIDDEN, never CRYPTPROTECT_LOCAL_MACHINE.
    if (crypt(source, nullptr, purpose, nullptr, nullptr, 1, result) == 0) {
      throw const FileSystemException('protection failed');
    }
    return Uint8List.fromList(result.ref.data.asTypedList(result.ref.size));
  } finally {
    source.ref.data.asTypedList(input.length).fillRange(0, input.length, 0);
    if (result.ref.data != nullptr) {
      result.ref.data
          .asTypedList(result.ref.size)
          .fillRange(0, result.ref.size, 0);
      free(result.ref.data.cast());
    }
  }
});

/// The application supplies its already excluded LocalAppData directory.
/// Hold an OS lock across check, staging, validation and publication.
class WindowsStore implements CredentialStore {
  WindowsStore(this.directory, {this.fixture = false});
  final String directory;
  final bool fixture;

  @override
  Future<Uint8List?> read() => Isolate.run(() => _access(null));

  @override
  Future<Uint8List> installIfAbsent(Uint8List candidate) =>
      Isolate.run(() => _access(candidate)!);

  Uint8List? _access(Uint8List? candidate) {
    if (!Platform.isWindows) throw UnsupportedError('DPAPI');
    final base = '$directory\\${fixture ? 'diagnostic' : 'installation'}';
    final lock = File('$base.lock').openSync(mode: FileMode.append);
    try {
      // Never park an isolate indefinitely behind a stalled first writer.
      for (var attempt = 0; ; attempt++) {
        try {
          lock.lockSync(FileLock.exclusive, 0, 1);
          break;
        } on FileSystemException catch (e) {
          if (e.osError?.errorCode != 33 || attempt >= 40) rethrow;
          sleep(const Duration(milliseconds: 25));
        }
      }
      final current = File('$base.dpapi');
      final staged = File('$base.pending');

      Uint8List? readSealed(File file) {
        try {
          final handle = file.openSync();
          try {
            final size = handle.lengthSync();
            if (size < 1 || size > 4096) throw const FormatException();
            return _dpapi(handle.readSync(size), false, fixture);
          } finally {
            handle.closeSync();
          }
        } on FileSystemException catch (e) {
          if (e.osError?.errorCode == 2) {
            return null; // ERROR_FILE_NOT_FOUND only.
          }
          rethrow;
        }
      }

      var value = readSealed(current);
      if (value == null) {
        // The lock file also witnesses a previously committed credential.
        if (lock.lengthSync() != 0) throw const FormatException();
        value = readSealed(staged);
        if (value == null) {
          if (candidate == null) return null;
          staged.createSync(exclusive: true);
          staged.writeAsBytesSync(
            _dpapi(candidate, true, fixture),
            flush: true,
          );
          value = readSealed(staged);
          if (value == null) throw const FormatException();
        }
        staged.renameSync(current.path);
      }
      if (lock.lengthSync() == 0) {
        lock.writeByteSync(1);
        lock.flushSync();
      }
      return value;
    } finally {
      lock.closeSync();
    }
  }
}
