import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:seekspan/app/app.dart';
import 'package:seekspan/app/services/app_services.dart';
import 'package:seekspan/core/database/database_exception.dart';
import 'package:seekspan/features/indexing/application/indexing_session.dart';
import 'package:seekspan/features/indexing/data/android/android_storage_access.dart';
import 'package:seekspan/features/indexing/domain/folder_summary.dart';
import 'package:seekspan/features/indexing/domain/scan_event.dart';
import 'package:seekspan/features/search/domain/search_page.dart';

import 'support/ui_fixture.dart';

Future<void> launch(
  WidgetTester tester,
  AppServices services, {
  Size size = const Size(1200, 800),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(SeekspanApp(initialize: () async => services));
  await tester.pumpAndSettle();
}

Future<void> tap(
  WidgetTester tester,
  String label, {
  bool settle = true,
}) async {
  await tester.tap(find.text(label).first);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

void main() {
  testWidgets('legacy Windows entries explain refresh before retrieval', (
    t,
  ) async {
    final app = uiFixture(
      initial: [
        const FolderSummary(
          'old',
          'Reports',
          1,
          null,
          null,
          needsIdentityRefresh: true,
        ),
      ],
    );
    await launch(t, app);
    await tap(t, 'Index');
    expect(
      find.textContaining('Refresh this folder for secure downloads'),
      findsOneWidget,
    );
    expect(find.textContaining('still search'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'input stays editable behind publication, old response cannot replace the new page',
    (tester) async {
      final session = ActiveIndexSession('one', 'run');
      final blocked = Completer<SearchPage>();
      final requests = <String>[];
      final app = uiFixture(
        initial: [fixtureFolder],
        start: (_) => session,
        lookup: (scope, cursor, id) async {
          requests.add(scope.text);
          if (id == 1) return blocked.future;
          return SearchPage([hit], null, id);
        },
      );
      final refresh = app.index.refresh('one');
      session.report(IndexPhase.publishing);
      await launch(tester, app);
      await tester.enterText(find.byType(TextField), 'first');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(find.byType(TextField), 'note');
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('note'), findsOneWidget);
      expect(find.textContaining('Searching the local index'), findsOneWidget);
      expect(requests, ['first']);
      session.completion.complete(
        const IndexResult('one', 'run', IndexOutcome.success),
      );
      await refresh;
      blocked.complete(const SearchPage([], null, 1));
      await tester.pumpAndSettle();
      expect(requests, ['first', 'note']);
      expect(find.text('Note.txt'), findsOneWidget);
    },
  );

  test(
    'a failed removal rechecks access and keeps the published entry',
    () async {
      final app = uiFixture(
        initial: [fixtureFolder],
        remove: (_) async => throw StateError('private'),
        read: (_) async => fixtureFolder.withOutcome(IndexOutcome.unauthorized),
      );
      await app.index.remove('one');
      expect(app.index.error, contains('Retry removal'));
      expect(app.index.folders['one']!.outcome, IndexOutcome.unauthorized);
      expect(app.index.folders['one']!.files, 1);
      expect(app.index.busy, isFalse);
      await app.close();
    },
  );

  test('disposing while the picker is open never starts a scan', () async {
    final picker = Completer<FolderSummary?>();
    final app = uiFixture(pick: () => picker.future);
    final adding = app.index.add();
    await app.close();
    picker.complete(fixtureFolder);
    await adding;
    expect(app.index.folders, isEmpty);
  });

  testWidgets(
    'startup failure is private and explicit retry opens only once across navigation',
    (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        SeekspanApp(
          initialize: () async {
            if (++calls == 1) throw StateError('private');
            return uiFixture();
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('private'), findsNothing);
      await tap(tester, 'Retry');
      await tap(tester, 'Go to Index');
      await tap(tester, 'Search');
      expect(calls, 2);
    },
  );

  test('cancelled picker unlocks actions, overlapping picker and removal never run', () async {
    final pick = Completer<FolderSummary?>();
    var picks = 0, removals = 0;
    final services = uiFixture(
      pick: () {
        picks++;
        return pick.future;
      },
      remove: (_) async {
        removals++;
        return true;
      },
    );
    final index = services.index;
    final adding = index.add();
    await index.add();
    await index.remove('one');
    expect(index.busy, isTrue);
    pick.complete(null);
    await adding;
    expect(index.folders, isEmpty);
    expect(picks, 1);
    expect(removals, 0);
    expect(index.busy, isFalse);
    expect(index.error, isNull);
    await services.close();
  });

  for (final (failure, message) in <(Object, String)>[
    (IndexOutcome.unauthorized, 'Access unavailable'),
    (IndexOutcome.busy, 'busy'),
    (
      const DatabaseException(DatabaseError.constraintViolation, 'private'),
      'already registered',
    ),
    (
      const SafAccessException(SafAccessError.unsupportedProvider),
      'device storage',
    ),
    (
      const SafAccessException(SafAccessError.persistenceFailed),
      'save read access',
    ),
  ]) {
    test(
      'registration failure shows $message without exposing details',
      () async {
        final app = uiFixture(pick: () async => throw failure);
        await app.index.add();
        expect(app.index.error, contains(message));
        expect(app.index.error, isNot(contains('private')));
        expect(app.index.folders, isEmpty);
        expect(app.index.busy, isFalse);
        await app.close();
      },
    );
  }

  testWidgets(
    'registration starts scanning, navigation retains staging and cancel waits for result',
    (tester) async {
      final session = ActiveIndexSession('one', 'run');
      final app = uiFixture(
        pick: () async => const FolderSummary('one', 'Fixture', 0, null, null),
        start: (_) => session,
      );
      await launch(tester, app, size: const Size(390, 844));
      await tap(tester, 'Go to Index');
      await tap(tester, 'Add folder', settle: false);
      session.report(
        IndexPhase.scanning,
        observed: const ScanProgress(
          filesDiscovered: 12,
          directoriesVisited: 3,
        ),
        staged: 12,
      );
      await tester.pump();
      expect(find.text('12 staged'), findsOneWidget);
      await tap(tester, 'Search');
      expect(session.cancelled, isFalse);
      session.report(
        IndexPhase.staging,
        observed: const ScanProgress(
          filesDiscovered: 24,
          directoriesVisited: 4,
        ),
      );
      await tap(tester, 'Index', settle: false);
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('24 found'), findsOneWidget);
      expect(find.text('Staging metadata'), findsOneWidget);
      session.report(IndexPhase.scanning, staged: 24);
      await tester.pump();
      await tap(tester, 'Cancel indexing', settle: false);
      expect(session.cancelled, isTrue);
      expect(app.index.busy, isTrue);
      session.completion.complete(
        const IndexResult('one', 'run', IndexOutcome.cancelled),
      );
      await tester.pumpAndSettle();
      expect(find.text('Indexing cancelled'), findsOneWidget);
      expect(find.textContaining('Previous index'), findsNothing);
    },
  );

  testWidgets(
    'publishing disables cancellation, invalidates pagination and updates count',
    (tester) async {
      final session = ActiveIndexSession('one', 'run');
      final app = uiFixture(
        initial: [fixtureFolder],
        start: (_) => session,
        read: (_) async => FolderSummary(
          'one',
          'Fixture',
          2,
          DateTime.utc(2026),
          IndexOutcome.success,
        ),
        lookup: (scope, after, id) async => SearchPage(
          [hit],
          id == 1
              ? SearchCursor(scope, hit.match, 'note.txt', hit.fileId)
              : null,
          id,
        ),
      );
      await launch(tester, app);
      await tester.enterText(find.byType(TextField), 'note');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      expect(app.search.hasMore, isTrue);
      await tap(tester, 'Index');
      await tap(tester, 'Refresh', settle: false);
      session.report(IndexPhase.publishing);
      await tester.pump();
      expect(find.textContaining('Finalizing index'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'Cancel indexing'),
            )
            .onPressed,
        isNull,
      );
      app.index.cancel();
      expect(session.cancelled, isFalse);
      session.completion.complete(
        const IndexResult('one', 'run', IndexOutcome.success),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('2 files'), findsOneWidget);
      expect(app.search.hasMore, isFalse);
      expect(app.search.length, 1);
    },
  );

  testWidgets(
    'keep and confirm removal update results and root selection only after success',
    (tester) async {
      var removed = 0;
      final app = uiFixture(
        initial: [fixtureFolder],
        remove: (_) async {
          removed++;
          return true;
        },
        lookup: (_, _, id) async =>
            SearchPage(removed == 0 ? [hit] : [], null, id),
      );
      await launch(tester, app);
      await tester.enterText(find.byType(TextField), 'note');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      await tap(tester, 'All folders');
      await tester.tap(find.byType(CheckedPopupMenuItem<String>).last);
      await tester.pumpAndSettle();
      expect(app.search.scope.rootId, 'one');
      await tap(tester, 'Index');
      await tester.tap(find.byTooltip('Remove Fixture'));
      await tester.pumpAndSettle();
      expect(find.textContaining('will not be deleted'), findsOneWidget);
      await tap(tester, 'Keep folder');
      expect(removed, 0);
      expect(app.search.length, 1);
      await tester.tap(find.byTooltip('Remove Fixture'));
      await tester.pumpAndSettle();
      await tap(tester, 'Remove folder');
      expect(find.text('No indexed folders'), findsOneWidget);
      expect(removed, 1);
      expect(app.search.scope.rootId, isNull);
      expect(app.search.length, 0);
    },
  );

  for (final outcome in [
    IndexOutcome.incomplete,
    IndexOutcome.unauthorized,
    IndexOutcome.unresolved,
  ]) {
    testWidgets(
      'historical metadata with $outcome, unknown size and time at different widths',
      (tester) async {
        final session = ActiveIndexSession('one', 'run');
        final app = uiFixture(
          initial: [fixtureFolder],
          start: (_) => session,
          read: (_) async => throw StateError('private'),
        );
        final refresh = app.index.refresh('one');
        session.completion.complete(IndexResult('one', 'run', outcome));
        await refresh;
        expect(
          app.index.folders['one']!.lastSuccess,
          fixtureFolder.lastSuccess,
        );
        await launch(tester, app);
        await tester.enterText(find.byType(TextField), 'note');
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pumpAndSettle();
        expect(find.text('Unknown'), findsOneWidget);
        expect(find.text('Unknown size'), findsOneWidget);
        expect(find.text('Note.txt'), findsOneWidget);
        expect(find.text('Fixture'), findsOneWidget);
        final warning = app.index.folders['one']!.warning!;
        expect(find.text(warning), findsOneWidget);
        tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.binding.setSurfaceSize(const Size(320, 580));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Note.txt').hitTestable(),
          150,
          scrollable: find.byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Modified Unknown'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tap(tester, 'Index');
        await tester.scrollUntilVisible(find.textContaining(warning), 150);
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Previous index'),
          outcome == IndexOutcome.unresolved ? findsNothing : findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Ctrl+F works from navigation, extension filters and clear reset the page',
    (tester) async {
      final app = uiFixture(initial: [fixtureFolder]);
      await launch(tester, app);
      await tap(tester, 'Index');
      await tester.sendKeyEvent(LogicalKeyboardKey.f3);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isTrue,
      );
      await tap(tester, 'Index');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isTrue,
      );
      await tester.enterText(find.byType(TextField), 'note');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      await tap(tester, 'Extension');
      await tester.enterText(find.byType(TextField).last, 'txt');
      await tester.pump();
      await tap(tester, 'Apply');
      expect(app.search.scope.extension, 'txt');
      await tap(tester, 'txt');
      await tap(tester, 'No extension');
      expect(app.search.scope.extension, '');
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(app.search.length, 0);
    },
  );
}
