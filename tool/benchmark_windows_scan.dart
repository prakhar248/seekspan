import 'dart:io';

import 'package:seekspan/features/indexing/data/windows/windows_file_scanner.dart';
import 'package:seekspan/features/indexing/domain/scan_summary.dart';

Future<void> main(List<String> arguments) async {
  if (!Platform.isWindows) {
    stderr.writeln(
      'This benchmark requires Windows and an NTFS temp directory.',
    );
    exitCode = 1;
    return;
  }
  final counts = (arguments.isEmpty ? ['1000', '10000', '100000'] : arguments)
      .map(int.tryParse)
      .toList();
  if (counts.any((count) => count == null || count < 1)) {
    stderr.writeln('Pass positive file counts, for example 1000 10000 100000.');
    exitCode = 64;
    return;
  }

  stdout.writeln(Platform.operatingSystemVersion);
  stdout.writeln('Dart ${Platform.version}');
  stdout.writeln('${Platform.numberOfProcessors} logical processors');
  stdout.writeln('Zero-byte files, 100 per bucket, 100 buckets per group.');
  stdout.writeln(
    'Three samples per size after fixture creation, caches uncontrolled.',
  );
  for (final count in counts.cast<int>()) {
    await _benchmark(count);
  }
}

Future<void> _benchmark(int count) async {
  final fixture = Directory.systemTemp.createTempSync('seekspan-scan-bench-');
  try {
    final support = Directory('${fixture.path}\\private')..createSync();
    final root = Directory('${fixture.path}\\tree')..createSync();
    final setup = Stopwatch()..start();
    const extensions = ['txt', 'json', 'pdf', 'jpg', 'unknown'];
    for (var first = 0; first < count; first += 100) {
      final bucket = Directory(
        '${root.path}\\g${first ~/ 10000}\\b${first ~/ 100}',
      );
      bucket.createSync(recursive: true);
      for (var index = first; index < first + 100 && index < count; index++) {
        File(
          '${bucket.path}\\file_$index.${extensions[index % extensions.length]}',
        ).createSync();
      }
    }
    setup.stop();
    stdout.writeln(
      '$count files, fixture setup ${setup.elapsedMilliseconds} ms',
    );
    final scanner = WindowsFileScanner.forSyntheticFixture(
      fixturePrivatePath: support.path,
    );
    for (var sample = 1; sample <= 3; sample++) {
      var observed = 0;
      final timer = Stopwatch()..start();
      final session = scanner.scan(root.path);
      await for (final batch in session.batches) {
        observed += batch.files.length;
      }
      final summary = await session.summary;
      timer.stop();
      if (summary.status != ScanStatus.complete ||
          observed != count ||
          summary.progress.filesDiscovered != count ||
          summary.progress.errors != 0 ||
          summary.progress.filesSkipped != 0) {
        throw StateError(
          'Expected $count files. Observed $observed with ${summary.status.name} '
          'and ${summary.progress.errors} errors (${summary.terminalIssue?.kind.name}).',
        );
      }
      final seconds =
          timer.elapsedMicroseconds / Duration.microsecondsPerSecond;
      stdout.writeln(
        '  $sample. ${seconds.toStringAsFixed(3)} s, ${(count / seconds).round()} files/s',
      );
    }
  } finally {
    fixture.deleteSync(recursive: true);
  }
}
