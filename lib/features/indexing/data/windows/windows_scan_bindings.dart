part of 'windows_scan_file_system.dart';

// HANDLE and pointer-sized fields use a native-width type on both ABIs.
final class _UnicodeString extends Struct {
  @Uint16()
  external int length;
  @Uint16()
  external int maximumLength;
  external Pointer<Uint16> buffer;
}

final class _ObjectAttributes extends Struct {
  @Uint32()
  external int length;
  @IntPtr()
  external int rootDirectory;
  external Pointer<_UnicodeString> objectName;
  @Uint32()
  external int attributes;
  external Pointer<Void> securityDescriptor;
  external Pointer<Void> securityQualityOfService;
}

final class _IoStatusBlock extends Struct {
  @IntPtr()
  external int statusOrPointer;
  @UintPtr()
  external int information;
}

final class _ByHandleFileInformation extends Struct {
  @Uint32()
  external int attributes;
  @Uint32()
  external int creationLow;
  @Uint32()
  external int creationHigh;
  @Uint32()
  external int accessLow;
  @Uint32()
  external int accessHigh;
  @Uint32()
  external int writeLow;
  @Uint32()
  external int writeHigh;
  @Uint32()
  external int volumeSerial;
  @Uint32()
  external int sizeHigh;
  @Uint32()
  external int sizeLow;
  @Uint32()
  external int links;
  @Uint32()
  external int indexHigh;
  @Uint32()
  external int indexLow;
}

final class _WindowsApi {
  _WindowsApi(Arena arena)
    : _kernel = _openLibrary(arena, 'kernel32.dll'),
      _nt = _openLibrary(arena, 'ntdll.dll');

  final DynamicLibrary _kernel;
  final DynamicLibrary _nt;

  static DynamicLibrary _openLibrary(Arena arena, String name) {
    final library = DynamicLibrary.open(name);
    arena.onReleaseAll(library.close);
    return library;
  }

  late final queryDosDevice = _kernel
      .lookupFunction<
        Uint32 Function(Pointer<Utf16>, Pointer<Utf16>, Uint32),
        int Function(Pointer<Utf16>, Pointer<Utf16>, int)
      >('QueryDosDeviceW');

  late final createFile = _kernel
      .lookupFunction<
        IntPtr Function(
          Pointer<Utf16>,
          Uint32,
          Uint32,
          Pointer<Void>,
          Uint32,
          Uint32,
          IntPtr,
        ),
        int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int, int)
      >('CreateFileW');

  late final createRelative = _nt
      .lookupFunction<
        Int32 Function(
          Pointer<IntPtr>,
          Uint32,
          Pointer<_ObjectAttributes>,
          Pointer<_IoStatusBlock>,
          Pointer<Int64>,
          Uint32,
          Uint32,
          Uint32,
          Uint32,
          Pointer<Void>,
          Uint32,
        ),
        int Function(
          Pointer<IntPtr>,
          int,
          Pointer<_ObjectAttributes>,
          Pointer<_IoStatusBlock>,
          Pointer<Int64>,
          int,
          int,
          int,
          int,
          Pointer<Void>,
          int,
        )
      >('NtCreateFile');

  late final setInfo = _nt
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<_IoStatusBlock>,
          Pointer<Void>,
          Uint32,
          Uint32,
        ),
        int Function(int, Pointer<_IoStatusBlock>, Pointer<Void>, int, int)
      >('NtSetInformationFile');

  late final read = _kernel
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<Uint8>,
          Uint32,
          Pointer<Uint32>,
          Pointer<Void>,
        ),
        int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>)
      >('ReadFile');
  late final write = _kernel
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<Uint8>,
          Uint32,
          Pointer<Uint32>,
          Pointer<Void>,
        ),
        int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>)
      >('WriteFile');
  late final flush = _kernel
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'FlushFileBuffers',
      );

  late final openFile = _nt
      .lookupFunction<
        Int32 Function(
          Pointer<IntPtr>,
          Uint32,
          Pointer<_ObjectAttributes>,
          Pointer<_IoStatusBlock>,
          Uint32,
          Uint32,
        ),
        int Function(
          Pointer<IntPtr>,
          int,
          Pointer<_ObjectAttributes>,
          Pointer<_IoStatusBlock>,
          int,
          int,
        )
      >('NtOpenFile');

  late final errorFromStatus = _nt
      .lookupFunction<Uint32 Function(Int32), int Function(int)>(
        'RtlNtStatusToDosError',
      );

  late final lastError = _kernel
      .lookupFunction<Uint32 Function(), int Function()>(
        'GetLastError',
        isLeaf: true,
      );

  late final closeHandle = _kernel
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

  late final volumeInformation = _kernel
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<Utf16>,
          Uint32,
          Pointer<Uint32>,
          Pointer<Uint32>,
          Pointer<Uint32>,
          Pointer<Utf16>,
          Uint32,
        ),
        int Function(
          int,
          Pointer<Utf16>,
          int,
          Pointer<Uint32>,
          Pointer<Uint32>,
          Pointer<Uint32>,
          Pointer<Utf16>,
          int,
        )
      >('GetVolumeInformationByHandleW');

  late final fileInformation = _kernel
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<_ByHandleFileInformation>),
        int Function(int, Pointer<_ByHandleFileInformation>)
      >('GetFileInformationByHandle');

  late final queryDirectory = _nt
      .lookupFunction<
        Int32 Function(
          IntPtr,
          IntPtr,
          Pointer<Void>,
          Pointer<Void>,
          Pointer<_IoStatusBlock>,
          Pointer<Uint8>,
          Uint32,
          Int32,
          Uint8,
          Pointer<_UnicodeString>,
          Uint8,
        ),
        int Function(
          int,
          int,
          Pointer<Void>,
          Pointer<Void>,
          Pointer<_IoStatusBlock>,
          Pointer<Uint8>,
          int,
          int,
          int,
          Pointer<_UnicodeString>,
          int,
        )
      >('NtQueryDirectoryFile');

  late final finalPath = _kernel
      .lookupFunction<
        Uint32 Function(IntPtr, Pointer<Utf16>, Uint32, Uint32),
        int Function(int, Pointer<Utf16>, int, int)
      >('GetFinalPathNameByHandleW');
}
