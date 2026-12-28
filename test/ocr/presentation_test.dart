import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:seekspan/features/ocr/application/ocr_controller.dart';
import 'package:seekspan/features/ocr/data/ocr_repository.dart';
import 'package:seekspan/features/ocr/presentation/ocr_screen.dart';
import 'package:seekspan/features/search/domain/search_page.dart';
import 'package:seekspan/features/search/presentation/search_screen.dart';

import '../support/ui_fixture.dart';

// This suite drives the view and the real settings actions. The pipeline
// suite covers the worker, SQLite persistence and recovery separately.
class _Settings extends Fake implements OcrRepository {
  bool enabled = true;
  final folders = {fixtureFolder.id};
  @override
  Future<OcrStatus> status() async => (
    enabled: enabled,
    roots: {...folders},
    counts: folders.isEmpty ? <String, int>{} : {'ready': 1, 'invalid': 2},
  );

  @override
  Future<void> enable(bool value) async {
    enabled = value;
  }

  @override
  Future<void> remove([String? id]) async {
    if (id == null) {
      folders.clear();
    } else {
      folders.remove(id);
    }
  }
}

void main() {
  testWidgets('pausing keeps text, removal requires confirmation', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final app = uiFixture(initial: [fixtureFolder]);
    final store = _Settings();
    var invalidations = 0;
    final ocr = OcrController(
      store,
      () => throw StateError('unexpected engine'),
      (_, _) => throw StateError('unexpected read'),
      (_) async => false,
      invalidate: () => invalidations++,
      changed: () {},
    )..visible(false);
    ocr.status = await store.status();
    addTearDown(ocr.close);
    addTearDown(app.close);
    await tester.pumpWidget(MaterialApp(home: OcrScreen(ocr, app.index)));
    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    expect(find.text('Damaged or empty image · 2'), findsOneWidget);
    await tap('Read image text');
    expect(store.enabled, isFalse);
    expect(find.text('Paused'), findsOneWidget);
    expect(find.textContaining('1 searchable'), findsOneWidget);
    await tap(fixtureFolder.name);
    await tap('Cancel');
    expect(store.folders, {fixtureFolder.id});
    expect(invalidations, 0);
    await tap('Remove all image text');
    await tap('Remove');
    expect(invalidations, 1);
    expect(store.folders, isEmpty);
    expect(find.textContaining('0 searchable'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final width in [340.0, 1220.0]) {
    testWidgets(
      'image snippets are highlighted as plain text at width $width',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 840));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final app = uiFixture(
          initial: [fixtureFolder],
          lookup: (scope, cursor, id) async => SearchPage(
            [
              LocalSearchResult(
                fileId: 'img',
                rootId: fixtureFolder.id,
                name: 'a.jpg',
                extension: 'jpg',
                sizeBytes: 42,
                modifiedAt: null,
                rootStatus: hit.rootStatus,
                match: FilenameMatch.imageText,
                snippet: 'Start <Exam> & finish',
              ),
            ],
            null,
            id,
          ),
        );
        addTearDown(app.close);
        await tester.pumpWidget(
          MaterialApp(
            theme: width < 400 ? ThemeData.dark() : ThemeData.light(),
            home: Scaffold(
              body: SearchScreen(
                search: app.search,
                index: app.index,
                openIndex: () {},
              ),
            ),
          ),
        );
        app.search.type('EXAM');
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        final label = find.text('Image text · Start <Exam> & finish');
        expect(label, findsOneWidget);
        final span = tester.widget<Text>(label).textSpan! as TextSpan;
        final marked = span.children!.whereType<TextSpan>().singleWhere(
          (s) => s.text == 'Exam',
        );
        expect(marked.style!.backgroundColor, isNotNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
