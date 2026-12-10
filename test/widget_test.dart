import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/app/app.dart';

const _emptyStates = {
  'Search': 'No files indexed yet',
  'Devices': 'No paired devices',
  'Index': 'No indexed folders',
  'Transfers': 'No transfers yet',
  'Settings': 'Appearance',
};

void main() {
  testWidgets('Launches into an editable search preview', (tester) async {
    await _launch(tester, const Size(390, 844));

    final input = find.widgetWithText(TextField, 'File name or extension');
    expect(input, findsOneWidget);
    expect(
      find.text('Your files. All your devices. One search.'),
      findsOneWidget,
    );
    expect(find.text('No files indexed yet'), findsOneWidget);
    expect(
      find.text('Preview only. Search is unavailable in this build.'),
      findsOneWidget,
    );

    await tester.enterText(input, 'notes.pdf');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(find.text('notes.pdf'), findsOneWidget);
    expect(find.text('No files indexed yet'), findsOneWidget);
  });

  testWidgets('Desktop rail opens every destination', (tester) async {
    await _launch(tester, const Size(1280, 800));

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Seekspan'), findsOneWidget);
    await _verifyDestinations(tester);
  });

  testWidgets('Mobile bar opens every destination', (tester) async {
    await _launch(tester, const Size(390, 844));

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    await _verifyDestinations(tester);
  });

  testWidgets('Keeps the destination selected across layout changes', (
    tester,
  ) async {
    await _launch(tester, const Size(1280, 800));
    await _openDestination(tester, 'Transfers');

    await tester.binding.setSurfaceSize(const Size(390, 844));
    await tester.pumpAndSettle();

    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      3,
    );
    expect(find.text('No transfers yet'), findsOneWidget);

    await tester.binding.setSurfaceSize(const Size(760, 600));
    await tester.pumpAndSettle();

    expect(
      tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex,
      3,
    );
    expect(find.text('No transfers yet'), findsOneWidget);
  });

  testWidgets('Appearance applies Light, Dark and System immediately', (
    tester,
  ) async {
    final dispatcher = tester.binding.platformDispatcher;
    dispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(dispatcher.clearPlatformBrightnessTestValue);

    await _launch(tester, const Size(390, 844));
    await _openDestination(tester, 'Settings');

    Brightness brightness() =>
        Theme.of(tester.element(find.text('Appearance'))).brightness;

    expect(brightness(), Brightness.dark);

    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.light);

    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.dark);

    dispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.dark);

    await tester.tap(find.text('System'));
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.light);
  });

  testWidgets('Small mobile layout can scroll with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await _launch(tester, const Size(320, 480));
    await _verifyDestinations(tester, scroll: true);

    final about = find.text('About Seekspan');
    await tester.scrollUntilVisible(about, 100);
    expect(about.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Short desktop layout keeps its rail scrollable', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await _launch(tester, const Size(1024, 300));

    final rail = find.byType(NavigationRail);
    final railScroll = find.descendant(
      of: rail,
      matching: find.byType(Scrollable),
    );
    final settings = find.descendant(of: rail, matching: find.text('Settings'));
    await tester.scrollUntilVisible(settings, 100, scrollable: railScroll);
    await _openDestination(tester, 'Settings');

    expect(find.text('Appearance'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _launch(WidgetTester tester, Size size) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(const SeekspanApp());
  await tester.pumpAndSettle();
}

Future<void> _openDestination(WidgetTester tester, String label) async {
  final navigation = find.byType(NavigationRail).evaluate().isNotEmpty
      ? find.byType(NavigationRail)
      : find.byType(NavigationBar);
  await tester.tap(find.descendant(of: navigation, matching: find.text(label)));
  await tester.pumpAndSettle();
}

Future<void> _verifyDestinations(
  WidgetTester tester, {
  bool scroll = false,
}) async {
  for (final destination in _emptyStates.entries) {
    await _openDestination(tester, destination.key);
    final content = find.text(destination.value);
    if (scroll) {
      await tester.scrollUntilVisible(
        content,
        100,
        scrollable: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
    }
    expect(content.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  }
}
