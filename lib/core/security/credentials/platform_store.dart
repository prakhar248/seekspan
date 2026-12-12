import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'credential_store.dart';
import 'windows_store.dart';

class PlatformStore implements CredentialStore {
  const PlatformStore() : _fixture = false;
  const PlatformStore._diagnostic() : _fixture = true;
  final bool _fixture;
  static const channel = MethodChannel('com.seekspan.seekspan/credentials.v1');

  @override
  Future<Uint8List?> read() => _access(null);

  @override
  Future<Uint8List> installIfAbsent(Uint8List candidate) async =>
      (await _access(candidate))!;

  Future<Uint8List?> _access(Uint8List? candidate) async {
    if (Platform.isWindows) {
      final store = WindowsStore(
        (await getApplicationCacheDirectory()).path,
        fixture: _fixture,
      );
      return candidate == null
          ? store.read()
          : store.installIfAbsent(candidate);
    }
    if (Platform.isAndroid) {
      return readAndroidRecord(_fixture, candidate);
    }
    throw UnsupportedError('credential protection unavailable');
  }

  static Future<Uint8List?> readAndroidRecord(
    bool fixture,
    Uint8List? candidate,
  ) async {
    // Flutter can return a read-only view into the platform message.
    final reply = await channel.invokeMethod<Uint8List>(
      fixture ? 'fixture' : 'installation',
      candidate,
    );
    return reply == null ? null : Uint8List.fromList(reply);
  }
}

class DiagnosticStore extends PlatformStore implements SyntheticStore {
  const DiagnosticStore() : super._diagnostic();
}
