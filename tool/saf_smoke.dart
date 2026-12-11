// Alternate Flutter entry point for a disposable package and a synthetic fixture.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:seekspan/features/indexing/data/android/android_file_scanner.dart';
import 'package:seekspan/features/indexing/data/android/android_storage_access.dart';
import 'package:seekspan/features/indexing/domain/scan_summary.dart';
import 'package:seekspan/features/indexing/domain/scanned_file.dart';

const _fixture =
    'content://com.android.externalstorage.documents/tree/primary%3ADocuments%2FSeekspanSafFixture36';
const _owner = 'fixture-owner';
const _access = AndroidStorageAccess();
const _scanner = AndroidFileScanner();

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (args.length == 1 && args.single == 'replay-fixture') {
    // Requires the grant previously issued through the real picker.
    try {
      debugPrint('SAF smoke: ${await verify()}');
      debugPrint('SAF smoke: ${await cancelScan()}');
      debugPrint('SAF smoke: ${await releaseFixture()}');
      final revoked = _scanner.scan(_fixture);
      await revoked.batches.drain<void>();
      final summary = await revoked.summary;
      debugPrint(
        'SAF smoke: ${summary.status.name} ${summary.terminalIssue?.kind.name}',
      );
    } on SafAccessException catch (error) {
      debugPrint('SAF smoke: ${error.reason.name}');
    }
    return;
  }
  runApp(const MaterialApp(home: _Smoke()));
}

Future<String> releaseFixture() async {
  final released = await _access.release(_fixture, owner: _owner);
  return '${released.name} / read ${await _access.hasPersistedRead(_fixture)}';
}

Future<String> verify() async {
  if (!await _access.hasPersistedRead(_fixture)) return 'Grant missing';
  final session = _scanner.scan(_fixture);
  final timer = Stopwatch()..start();
  final files = <ScannedFile>[];
  await for (final batch in session.batches) {
    files.addAll(batch.files);
  }
  final summary = await session.summary;
  timer.stop();
  if (summary.status != ScanStatus.complete) {
    return '${summary.status.name} ${summary.terminalIssue?.kind.name ?? ''}';
  }
  final paths = {for (final file in files) file.relativePath: file};
  final empty = paths['nested/雪.TXT'];
  if (paths.length != files.length ||
      empty?.sizeBytes != 0 ||
      empty?.extension != 'txt' ||
      paths['same.bin']?.sizeBytes != 3 ||
      paths['nested/same.bin']?.sizeBytes != 4 ||
      files.any((f) => !f.locator.startsWith('$_fixture/document/')) ||
      paths['same.bin']?.locator == paths['nested/same.bin']?.locator) {
    return 'Unexpected metadata';
  }
  return 'Verified ${files.length} files in ${timer.elapsedMilliseconds} ms';
}

Future<String> cancelScan() async {
  final session = _scanner.scan(_fixture);
  final subscription = session.batches.listen((_) {});
  final first = Completer<void>();
  subscription.onData((_) {
    subscription.pause();
    if (!first.isCompleted) first.complete();
  });
  await Future.any([first.future, session.summary]);
  final result = await session.cancel();
  await subscription.cancel();
  return result.status.name;
}

class _Smoke extends StatefulWidget {
  const _Smoke();
  @override
  State<_Smoke> createState() => _SmokeState();
}

class _SmokeState extends State<_Smoke> {
  String status = 'Ready';
  bool busy = false;

  Future<void> run(Future<String> Function() operation) async {
    setState(() => busy = true);
    try {
      status = await operation();
    } catch (e) {
      status = e is SafAccessException
          ? 'Failed ${e.reason.name}'
          : 'Fixture check failed';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<String> pick() async {
    final tree = await _access.pickTree(owner: _owner, initialTree: _fixture);
    if (tree == null) return 'Picker cancelled';
    if (tree != _fixture) {
      await _access.release(tree, owner: _owner);
      return 'Select the dedicated synthetic fixture';
    }
    return await _access.hasPersistedRead(tree)
        ? 'Read persisted'
        : 'Grant missing';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(status),
            for (final (label, action) in <(String, Future<String> Function())>[
              ('Authorize fixture', pick),
              ('Verify fixture', verify),
              ('Cancel scan', cancelScan),
              ('Release fixture', releaseFixture),
            ])
              TextButton(
                onPressed: busy ? null : () => run(action),
                child: Text(label),
              ),
          ],
        ),
      ),
    ),
  );
}
