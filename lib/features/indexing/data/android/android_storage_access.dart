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
  cleanupPending,
  invalidRegistry,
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

typedef SafIntent = ({String token, String owner, String tree, String kind});

enum SafDecision { keep, shared, release }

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
  Future<String?> pickTree({
    required String owner,
    String? initialTree,
    String? database,
  }) async {
    final result = await _call('pick', {
      'owner': owner,
      'initialTree': ?initialTree,
      'database': ?database,
    });
    if (result == null) return null;
    if (result is String && isSafTree(result)) return result;
    throw const SafAccessException(SafAccessError.invalidRoot);
  }

  Future<SafIntent?> pending(String database) async {
    final result = await _call('pending', {'database': database});
    if (result == null) return null;
    if (result
        case {
          'token': final String token,
          'tree': final String tree,
          'owner': final String owner,
          'kind': final String kind,
        }
        when isSafTree(tree) &&
            RegExp(r'^index-[0-9a-f]{32}$').hasMatch(owner) &&
            RegExp(r'^[0-9a-f]{64}$').hasMatch(token) &&
            (kind == 'add' || kind == 'remove')) {
      return (token: token, owner: owner, tree: tree, kind: kind);
    }
    throw const SafAccessException(SafAccessError.invalidRegistry);
  }

  Future<void> prepareRemoval(
    String database,
    String tree,
    String owner,
  ) async {
    if (await _call('prepareRemoval', {
          'database': database,
          'tree': tree,
          'owner': owner,
        }) !=
        true) {
      throw const SafAccessException(SafAccessError.ioFailure);
    }
  }

  Future<SafRelease> settle(
    String database,
    SafIntent intent,
    SafDecision decision,
  ) async {
    final result = await _call('settle', {
      'database': database,
      'token': intent.token,
      'decision': decision.name,
    });
    return SafRelease.values.asNameMap()[result] ??
        (throw const SafAccessException(SafAccessError.ioFailure));
  }

  Future<String> folderName(String tree, {required String owner}) async {
    final name = await _call('folderName', {'tree': tree, 'owner': owner});
    if (name is String && name.trim().isNotEmpty && !name.contains('/')) {
      return name;
    }
    throw const SafAccessException(SafAccessError.invalidRoot);
  }

  Future<bool> probeRoot(String tree, {required String owner}) async =>
      await _call('probeRoot', {'tree': tree, 'owner': owner}) == true;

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
