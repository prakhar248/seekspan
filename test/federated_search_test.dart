import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:seekspan/core/networking/protocol/search_message.dart';
import 'package:seekspan/core/networking/transport/diagnostic_transport.dart';
import 'package:seekspan/features/search/application/federated_search_coordinator.dart';
import 'package:seekspan/features/search/presentation/search_screen.dart';

import 'support/ui_fixture.dart';

import 'package:seekspan/features/transfers/application/transfer_coordinator.dart';

class _Network extends ChangeNotifier implements SearchNetwork {
  @override
  bool enabled = true;
  @override
  Map<String, String> searchPeers = {'b': 'Device B', 'a': 'Device A'};
  final requests =
      <
        ({
          String id,
          SearchRequest req,
          SearchCancellation cancel,
          Completer<SearchReply> result,
        })
      >[];
  @override
  Future<SearchReply> requestPage(
    String id,
    SearchRequest request,
    SearchCancellation cancel,
  ) {
    final result = Completer<SearchReply>();
    requests.add((id: id, req: request, cancel: cancel, result: result));
    return result.future;
  }

  void respond(
    int i, {
    String name = 'Note.txt',
    int count = 1,
    int start = 0,
    String? next,
    String? reference,
  }) {
    final call = requests[i];
    call.result.complete(
      SearchReply([
        for (int j = start; j < start + count; j++)
          SearchHit(
            j.toRadixString(16).padLeft(32, '0'),
            name,
            10,
            10,
            call.req,
            reference: reference,
          ),
      ], next),
    );
  }

  void change({bool online = true}) {
    enabled = online;
    searchPeers = {};
    notifyListeners();
  }
}

void main() {
  const wait = Duration(milliseconds: 250);
  const all = FederatedSearchCoordinator.all;
  late _Network net;

  testWidgets(
    'local default, incremental merge, duplicate names and source ordering',
    (t) async {
      final app = uiFixture(initial: [fixtureFolder]);
      addTearDown(app.close);
      final s = app.search;
      net = _Network();
      s.attach(net);
      s.type('note');
      await t.pump(wait);
      expect(net.requests, isEmpty);
      expect(s.visibleCount, 1);
      s.selectSource(all);
      await t.pump();
      expect(s.waiting, isTrue);
      expect(s.visibleCount, 1);
      net.respond(0);
      await t.pump();
      expect(s.visibleCount, 2);
      net.respond(1);
      await t.pump();
      expect(List.generate(3, (i) => s.visible(i).source), ['', 'a', 'b']);
      expect(s.visible(1).local, isNull);
      expect(s.visible(1).id, s.visible(2).id);
      net.change();
      expect(s.visibleCount, 0);
      expect(s.remote, isFalse);
      await t.pump();
      expect(s.visibleCount, 1);
    },
  );

  testWidgets('two workers, queued timeout, partial failures and deadline', (
    t,
  ) async {
    final app = uiFixture(initial: [fixtureFolder]);
    addTearDown(app.close);
    net = _Network()
      ..searchPeers = {for (var i = 0; i < 10; i++) '$i': 'device $i'};
    final s = app.search
      ..attach(net)
      ..selectSource(all)
      ..type('note');
    await t.pump(wait);
    expect(net.requests, hasLength(2));
    net.respond(0);
    net.requests[1].result.completeError(TransportFailure.authentication);
    await t.pump();
    expect(net.requests, hasLength(4));
    expect(s.visibleCount, 2);
    expect(s.federation!.pages[1].status, PeerStatus.authentication);
    await t.pump(const Duration(seconds: 4));
    expect(net.requests[2].cancel.cancelled, isTrue);
    await t.pump(const Duration(seconds: 5));
    expect(s.waiting, isFalse);
    expect(s.federation!.pages.last.status, PeerStatus.timeout);
    expect(s.visibleCount, 2);
    for (final r in net.requests.skip(2)) {
      r.result.completeError(TransportFailure.closed);
    }
    await t.pump();
  });

  testWidgets('rapid edits, late replies and errors, disable and disposal', (
    t,
  ) async {
    final app = uiFixture();
    net = _Network();
    final s = app.search
      ..attach(net)
      ..selectSource(all)
      ..type('note');
    await t.pump(wait);
    s.type('x');
    s.type('next');
    expect(net.requests.every((r) => r.cancel.cancelled), isTrue);
    await t.pump(wait);
    expect(net.requests.length, 4);
    net.respond(2, name: 'next.txt');
    net.respond(0);
    net.requests[1].result.completeError(TransportFailure.timeout);
    await t.pump();
    expect(s.visibleCount, 1);
    expect(s.visible(0).name, 'next.txt');
    expect(s.federation!.partial, isFalse);
    net.change(online: false);
    expect(s.remote, isFalse);
    expect(s.visibleCount, 0);
    expect(net.requests.last.cancel.cancelled, isTrue);
    await app.close();
    net.respond(3, name: 'next.txt');
    await t.pump();
  });

  testWidgets(
    'one selected source, bounded pages, invalidation on failed continuation',
    (t) async {
      final app = uiFixture(initial: [fixtureFolder]);
      addTearDown(app.close);
      net = _Network();
      final s = app.search
        ..attach(net)
        ..selectSource('b')
        ..type('note');
      await t.pump(wait);
      expect(net.requests.single.id, 'b');
      for (var i = 0; i < 5; i++) {
        net.respond(i, start: i * 20, count: 20, next: '$i' * 32);
        await t.pump();
        s.moreSources();
      }
      expect(s.visibleCount, 100);
      expect(s.federation!.pages.single.capped, isTrue);
      expect(net.requests.length, 5);
      s.refresh();
      net.respond(5, next: 'a' * 32);
      await t.pump();
      s.moreSources();
      expect(net.requests.last.req.cursor, 'a' * 32);
      net.requests.last.result.complete(const SearchReply.unavailable());
      await t.pump();
      expect(s.visibleCount, 0);
      expect(s.federation!.partial, isTrue);
    },
  );

  testWidgets('last session cancels on shutdown', (t) async {
    final app = uiFixture();
    net = _Network();
    app.search
      ..attach(net)
      ..selectSource('a')
      ..type('note');
    await t.pump(wait);
    await app.close();
    expect(net.requests.single.cancel.cancelled, isTrue);
    net.respond(0);
    await t.pump();
  });

  for (final mobile in [false, true]) {
    testWidgets(
      'scope, source, status and pagination on ${mobile ? "large dark phone" : "light desktop"}',
      (t) async {
        await t.binding.setSurfaceSize(
          mobile ? const Size(340, 760) : const Size(1280, 860),
        );
        addTearDown(() => t.binding.setSurfaceSize(null));
        final app = uiFixture(initial: [fixtureFolder]);
        addTearDown(app.close);
        net = _Network();
        app.search.attach(net);
        await t.pumpWidget(
          MaterialApp(
            theme: mobile ? ThemeData.dark() : ThemeData.light(),
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(
                  textScaler: TextScaler.linear(mobile ? 1.75 : 1),
                ),
                child: SearchScreen(
                  search: app.search,
                  index: app.index,
                  openIndex: () {},
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('This device'), findsOneWidget);
        await t.enterText(find.byType(TextField), 'note');
        await t.pump(wait);
        expect(net.requests, isEmpty);
        await t.tap(find.byTooltip('Search scope'));
        await t.pumpAndSettle();
        await t.tap(
          find.widgetWithText(
            CheckedPopupMenuItem<String>,
            'All available devices',
          ),
        );
        await t.pump(const Duration(milliseconds: 350));
        await t.pump();
        net.respond(0, next: 'a' * 32);
        net.requests[1].result.completeError(TransportFailure.disconnected);
        await t.pumpAndSettle();
        expect(find.textContaining('Offline or unreachable'), findsOneWidget);
        expect(find.textContaining('Partial results'), findsOneWidget);
        await t.scrollUntilVisible(
          find.text('Load more per device'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await t.pumpAndSettle();
        expect(find.textContaining('Device B'), findsWidgets);
        await t.tap(find.text('Load more per device'));
        await t.pump();
        net.requests.last.result.completeError(TransportFailure.timeout);
        await t.pumpAndSettle();
        expect(find.textContaining('Timed out'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }
  testWidgets('remote search and type filters work without local folders', (
    t,
  ) async {
    final app = uiFixture();
    addTearDown(app.close);
    net = _Network();
    app.search.attach(net);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SearchScreen(
            search: app.search,
            index: app.index,
            openIndex: () {},
          ),
        ),
      ),
    );
    expect(find.text('All folders'), findsNothing);
    expect(find.text('Extension'), findsNothing);
    await t.tap(find.byTooltip('Search scope'));
    await t.pumpAndSettle();
    await t.tap(
      find.widgetWithText(
        CheckedPopupMenuItem<String>,
        'All available devices',
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Extension'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'note');
    await t.pump(wait);
    net.respond(0);
    net.respond(1);
    await t.pumpAndSettle();
    expect(find.text('Note.txt'), findsWidgets);
    expect(find.text('Find your files'), findsNothing);
  });

  testWidgets('only a remote offer enables Download', (t) async {
    final app = uiFixture();
    addTearDown(app.close);
    net = _Network();
    final tc = TransferCoordinator(
      () => throw StateError('failed picker'),
      (_, _, _, _, _) async {},
    );
    addTearDown(tc.close);
    app.search
      ..attach(net)
      ..selectSource(all)
      ..type('note');
    var opened = false;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SearchScreen(
            search: app.search,
            index: app.index,
            openIndex: () {},
            transfers: tc,
            showTransfers: () {
              opened = true;
            },
          ),
        ),
      ),
    );
    await t.pump(wait);
    net.respond(0);
    net.respond(1, reference: 'd' * 32);
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.text('Download'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Download'), findsOneWidget);
    expect(find.textContaining('Android picker'), findsOneWidget);
    expect(find.textContaining('Search only'), findsOneWidget);
    await t.tap(find.text('Download'));
    expect(opened, isTrue);
    expect(tc.sessions.single.result!.reference, 'd' * 32);
  });
  for (final online in [false, true]) {
    testWidgets(
      'remote choices disabled without ${online ? "peers" : "networking"}',
      (t) async {
        final app = uiFixture();
        addTearDown(app.close);
        net = _Network()..change(online: online);
        app.search.attach(net);
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SearchScreen(
                search: app.search,
                index: app.index,
                openIndex: () {},
              ),
            ),
          ),
        );
        await t.tap(find.byTooltip('Search scope'));
        await t.pumpAndSettle();
        expect(
          find.textContaining(
            online ? 'Pair a device' : 'Turn on Connect nearby devices',
          ),
          findsOneWidget,
        );
        app.search.selectSource(all);
        expect(app.search.remote, isFalse);
      },
    );
  }
}
