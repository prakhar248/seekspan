import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:pointycastle/digests/sha256.dart';

import '../../../core/networking/protocol/diagnostic_http.dart';
import '../../../core/networking/protocol/retrieval.dart';
import '../../indexing/data/windows/windows_scan_file_system.dart';

bool safeDownloadName(String name) {
  if (name.isEmpty ||
      name.trim() != name ||
      name.endsWith('.') ||
      name.length > 255 ||
      utf8.encode(name).length > 255 ||
      name.runes.any((c) => c >= 0xd800 && c <= 0xdfff) ||
      RegExp(r'[\x00-\x1f\x7f/\\:*?"<>|\u202a-\u202e\u2066-\u2069]')
          .hasMatch(name)) {
    return false;
  }
  final stem = name.split('.').first.trimRight().toUpperCase();
  return !RegExp(
    r'^(CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|COM[0-9¹²³]|LPT[0-9¹²³])$',
  ).hasMatch(stem);
}

/// Both native adapters hash on the I/O worker. One session owns exactly
/// one source or one new temporary destination until close.
abstract interface class TransferStorage {
  Future<void> open(Map<String, Object?> observation);
  Future<bool> stage(String name, int size);
  Future<Uint8List> read(int count);
  Future<void> write(Uint8List chunk);
  Future<Uint8List> digest();
  Future<bool> pick();
  Future<void> publish();
  Future<void> close();
}

TransferStorage platformStorage(List<String> paths) => Platform.isWindows
    ? WindowsStorage(paths)
    : Platform.isAndroid
    ? AndroidStorage()
    : throw FileFailure.storage;

class WindowsStorage implements TransferStorage {
  WindowsStorage(this.paths, {this.pickFolder});
  final List<String> paths;
  final Future<String?> Function()? pickFolder;
  final _port = ReceivePort();
  late final _replies = StreamIterator<dynamic>(_port);
  SendPort? _worker;
  Future<dynamic>? _writing;
  bool _cleanupFailed = false;
  late final String _name;

  Future<dynamic> _next() async {
    if (!await _replies.moveNext() || _replies.current == null) {
      _worker = null;
      throw FileFailure.storage;
    }
    if (_replies.current == false) {
      _cleanupFailed = true;
      throw FileFailure.storage;
    }
    return _replies.current;
  }

  Future<void> _start(Map<String, Object?>? row, String? folder) async {
    await Isolate.spawn(
      _runWindowsTransfer,
      (_port.sendPort, paths, row, folder),
      onExit: _port.sendPort,
      errorsAreFatal: true,
      onError: _port.sendPort,
    );
    _worker = await _next() as SendPort;
  }

  Future<dynamic> _call(Object op) {
    _worker!.send(op);
    return _next();
  }

  @override
  Future<void> open(Map<String, Object?> observation) =>
      _start(observation, null);
  @override
  Future<bool> stage(String name, int size) async {
    if (!safeDownloadName(name)) throw FileFailure.storage;
    _name = name;
    final folder =
        await (pickFolder?.call() ??
            const MethodChannel('com.seekspan.seekspan/folders')
                .invokeMethod<String>('download'));
    if (folder == null) return false;
    await _start(null, folder);
    return true;
  }

  @override
  Future<Uint8List> read(int count) async => await _call(count) as Uint8List;
  @override
  Future<void> write(Uint8List chunk) async {
    final pending = _writing = _call(chunk);
    try {
      await pending;
    } finally {
      _writing = null;
    }
  }

  @override
  Future<Uint8List> digest() async => await _call('digest') as Uint8List;
  @override
  Future<bool> pick() async => true;
  @override
  Future<void> publish() async {
    await _call((_name,));
  }

  @override
  Future<void> close() async {
    try {
      // Socket cancellation can win the race with a pending disk write.
      // Only one consumer may advance the worker reply iterator.
      try {
        await _writing;
      } catch (_) {
        // _next has already recorded the worker exit.
      }
      if (_worker != null) {
        _worker!.send(false);
        while (await _replies.moveNext() && _replies.current != null) {
          if (_replies.current == false) _cleanupFailed = true;
        }
      }
      if (_cleanupFailed) throw FileFailure.storage;
    } finally {
      _port.close();
    }
  }
}

Future<void> _runWindowsTransfer(
  (SendPort, List<String>, Map<String, Object?>?, String?) args,
) async {
  final (reply, paths, row, folder) = args;
  final arena = Arena();
  final commands = ReceivePort();
  WindowsTransfer? file;
  try {
    file = WindowsTransfer(arena);
    if (row == null) {
      file.create(folder!, requestId(), paths);
    } else {
      file.openSource(row, paths);
    }
    final hash = SHA256Digest();
    reply.send(commands.sendPort);
    await for (final command in commands) {
      if (command == false) break;
      if (command is int) {
        final bytes = file.read(command);
        hash.update(bytes, 0, bytes.length);
        // The native scratch allocation is reused on the next demand.
        reply.send(Uint8List.fromList(bytes));
      } else if (command is Uint8List) {
        file.write(command);
        hash.update(command, 0, command.length);
        reply.send(true);
      } else if (command == 'digest') {
        if (row != null) file.finishRead();
        final bytes = Uint8List(32);
        hash.doFinal(bytes, 0);
        reply.send(bytes);
      } else if (command is (String,)) {
        file.publish(command.$1);
        reply.send(true);
      }
    }
  } catch (_) {
    // Exit is the failure signal. Never relay native paths or errors.
  } finally {
    commands.close();
    try {
      file?.close();
    } catch (_) {
      // A distinct marker precedes the exit signal. Never send an OS error.
      reply.send(false);
    } finally {
      arena.releaseAll();
    }
  }
}

class AndroidStorage implements TransferStorage {
  AndroidStorage({this.images = false});
  final bool images;
  static const _images = MethodChannel('com.seekspan.seekspan/imageSource');
  static const _channel = MethodChannel('com.seekspan.seekspan/transfer');
  static Future<bool> supported() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('supported') == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  final _id = requestId();
  Future<void> checkRead() => _call<void>('checkRead');
  Future<void> interrupt() async {
    try {
      await _call<void>('interrupt');
    } catch (_) {
      // Shutdown may already have detached the channel.
    }
  }

  Future<T?> _call<T>(String method, [Map<String, Object?> args = const {}]) =>
      (images ? _images : _channel).invokeMethod<T>(method, {
        'session': _id,
        ...args,
      });
  @override
  Future<void> open(Map<String, Object?> observation) =>
      _call<void>('open', observation);
  @override
  Future<bool> stage(String name, int size) async {
    if (!safeDownloadName(name)) throw FileFailure.storage;
    await _call<void>('stage', {'name': name, 'size': size});
    return true;
  }

  @override
  Future<Uint8List> read(int count) async =>
      (await _call<Uint8List>('read', {'count': count}))!;
  @override
  Future<void> write(Uint8List chunk) => _call<void>('write', {'bytes': chunk});
  @override
  Future<Uint8List> digest() async => (await _call<Uint8List>('digest'))!;
  @override
  Future<bool> pick() async => (await _call<bool>('pick')) == true;
  @override
  Future<void> publish() => _call<void>('publish');
  @override
  Future<void> close() => _call<void>('close');
}
