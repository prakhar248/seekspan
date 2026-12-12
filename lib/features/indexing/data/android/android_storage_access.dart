import 'package:flutter/services.dart';

const androidSafChannel = MethodChannel('com.seekspan.seekspan/saf.v1');

enum SafRelease { released, retained, absent }

enum SafAccessError {
  invalidArgument,
  invalidRoot,
  unsupportedProvider,
  accessDenied,
  temporaryGrant,
  persistenceFailed,
  releaseFailed,
  activityUnavailable,
  busy,
  detached,
  ioFailure,
}

final class SafAccessException implements Exception {
  const SafAccessException(this.reason);
  final SafAccessError reason;
}

bool isSafTree(String text) {
  final uri = Uri.tryParse(text);
  return text.length <= 16384 &&
      uri != null &&
      uri.scheme == 'content' &&
      uri.authority == 'com.android.externalstorage.documents' &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      uri.pathSegments.length == 2 &&
      uri.pathSegments.first == 'tree' &&
      uri.pathSegments.last.isNotEmpty;
}

/// Each independently registered root needs its own stable, non-secret owner key.
final class AndroidStorageAccess {
  const AndroidStorageAccess({this.channel = androidSafChannel});
  final MethodChannel channel;

  Future<Object?> _call(String method, Map<String, String> args) async {
    try {
      return await channel.invokeMethod<Object?>(method, args);
    } on PlatformException catch (e) {
      throw SafAccessException(
        SafAccessError.values.asNameMap()[e.code] ?? SafAccessError.ioFailure,
      );
    } on MissingPluginException {
      throw const SafAccessException(SafAccessError.activityUnavailable);
    }
  }

  /// Invoke from an explicit user gesture. Null means picker cancellation.
  Future<String?> pickTree({required String owner, String? initialTree}) async {
    final result = await _call('pick', {
      'owner': owner,
      'initialTree': ?initialTree,
    });
    if (result == null) return null;
    if (result is String && isSafTree(result)) return result;
    throw const SafAccessException(SafAccessError.invalidRoot);
  }

  Future<String> folderName(String tree, {required String owner}) async {
    final name = await _call('folderName', {'tree': tree, 'owner': owner});
    if (name is String && name.trim().isNotEmpty && !name.contains('/')) {
      return name;
    }
    throw const SafAccessException(SafAccessError.invalidRoot);
  }

  Future<bool> hasPersistedRead(String tree, {String? owner}) async {
    final result = await _call('hasRead', {'tree': tree, 'owner': ?owner});
    if (result is bool) return result;
    throw const SafAccessException(SafAccessError.ioFailure);
  }

  Future<SafRelease> release(String tree, {required String owner}) async {
    final result = await _call('release', {'tree': tree, 'owner': owner});
    return SafRelease.values.asNameMap()[result] ??
        (throw const SafAccessException(SafAccessError.ioFailure));
  }
}
