import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// A versioned marker in private app support. Contains no device or file data.
class IntroductionPreference {
  IntroductionPreference({this.directory = getApplicationSupportDirectory});
  final Future<Directory> Function() directory;

  Future<File> _marker() async =>
      File.fromUri((await directory()).uri.resolve('intro-v1.done'));

  Future<bool> completed() async {
    try {
      return await (await _marker()).exists();
    } catch (_) {
      return false;
    }
  }

  Future<bool> complete() async {
    try {
      await (await _marker()).create(recursive: true);
      return true;
    } catch (_) {
      return false;
    }
  }
}
