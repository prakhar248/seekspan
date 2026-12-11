import 'package:path_provider/path_provider.dart';

Future<List<String>> resolveWindowsApplicationPrivatePaths() async {
  // DatabaseService.open uses this same support directory for its default DB.
  final directories = await Future.wait([
    getApplicationSupportDirectory(),
    getApplicationCacheDirectory(),
  ]);
  return directories.map((directory) => directory.path).toList();
}
