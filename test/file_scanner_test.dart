import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/features/indexing/data/windows/windows_file_scanner.dart';
import 'package:seekspan/features/indexing/domain/scan_event.dart';
import 'package:seekspan/features/indexing/domain/scan_summary.dart';
import 'package:seekspan/features/indexing/domain/scanned_file.dart';

void main() {
  test(
    'normalizes the final extension without treating a leading dot as one',
    () {
      const cases = {
        'README': '',
        'report.PDF': 'pdf',
        'a..tar.GZ': 'gz',
        '.gitignore': '',
        '.config.JSON': 'json',
        'report.txt.': '',
        'é.Ü': 'ü',
      };
      for (final entry in cases.entries) {
        expect(scanFileExtension(entry.key), entry.value);
      }
    },
  );

  test(
    'cancellation before listening settles once without validating the root',
    () async {
      final scan = WindowsFileScanner.forSyntheticFixture(
        fixturePrivatePath: '',
      ).scan('');
      final first = await scan.cancel();
      expect(first.status, ScanStatus.cancelled);
      expect(await scan.cancel(), same(first));
      expect(await scan.summary, same(first));
      expect(await scan.batches.toList(), isEmpty);
    },
  );

  test(
    'reports unsupported platform without loading Windows libraries',
    () async {
      final scan = WindowsFileScanner.forSyntheticFixture(
        fixturePrivatePath: '',
      ).scan('');
      expect(await scan.batches.toList(), isEmpty);
      final result = await scan.summary;
      expect(result.status, ScanStatus.rootFailed);
      expect(result.terminalIssue?.kind, ScanIssueKind.unsupportedPlatform);
    },
    skip: Platform.isWindows,
  );
}
