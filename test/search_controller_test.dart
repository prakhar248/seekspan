import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:seekspan/core/database/database_exception.dart';
import 'package:seekspan/features/search/domain/search_page.dart';
import 'package:seekspan/features/search/presentation/filename_search_controller.dart';

import 'support/ui_fixture.dart';

void main() {
  const wait = Duration(milliseconds: 250);
  late FilenameSearchController search;
  late List<
    ({
      SearchScope scope,
      SearchCursor? after,
      int id,
      Completer<SearchPage> reply,
    })
  >
  calls;
  setUp(() {
    calls = [];
    search = FilenameSearchController((scope, after, id) {
      final reply = Completer<SearchPage>();
      calls.add((scope: scope, after: after, id: id, reply: reply));
      return reply.future;
    });
  });
  void respond({bool more = false}) {
    final call = calls.last;
    call.reply.complete(
      SearchPage(
        [hit],
        more
            ? SearchCursor(call.scope, hit.match, 'note.txt', hit.fileId)
            : null,
        call.id,
      ),
    );
  }

  testWidgets(
    'empty text is idle and rapid input forwards only the final literal',
    (tester) async {
      search.type('  ');
      await tester.pump(wait);
      expect(calls, isEmpty);
      search.type('a');
      await tester.pump(const Duration(milliseconds: 200));
      const term = '  %_ "雪  🚀 ';
      search.type(term);
      await tester.pump(const Duration(milliseconds: 249));
      expect(calls, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      expect(calls.single.scope.text, term);
      search.type('');
      respond();
      await tester.pump();
      expect(search.length, 0);
      expect(search.loading, isFalse);
    },
  );
  for (final fail in [true, false]) {
    testWidgets(
      'one outstanding call coalesces and ignores stale ${fail ? "errors" : "rows"}',
      (tester) async {
        search.type('first');
        await tester.pump(wait);
        for (var i = 0; i < 8; i++) {
          search.type('term$i');
          await tester.pump(wait);
        }
        expect(calls.length, 1);
        if (fail) {
          calls.single.reply.completeError(StateError('private'));
        } else {
          respond();
        }
        await tester.pump();
        expect(calls.length, 2);
        expect(calls.last.scope.text, 'term7');
        expect(search.length, 0);
        expect(search.error, isNull);
        expect(search.loading, isTrue);
        respond();
        await tester.pump();
        expect(search[0], hit);
      },
    );
  }
  testWidgets(
    'stale completion before debounce expires cannot dispatch early',
    (tester) async {
      search.type('first');
      await tester.pump(wait);
      search.type('next');
      respond();
      await tester.pump();
      expect(calls.length, 1);
      await tester.pump(wait);
      expect(calls.length, 2);
    },
  );
  testWidgets('busy supports retry and failed pages preserve rows and cursor', (
    tester,
  ) async {
    search.type('note');
    await tester.pump(wait);
    respond(more: true);
    await tester.pump();
    search.moreOrRetry();
    search.moreOrRetry();
    expect(calls.length, 2);
    expect(calls.last.after!.fileId, hit.fileId);
    calls.last.reply.completeError(
      const DatabaseException(DatabaseError.busy, 'private'),
    );
    await tester.pump();
    expect(search.error, contains('busy'));
    expect(search.length, 1);
    search.moreOrRetry();
    expect(calls.last.after, same(calls[1].after));
    respond();
    await tester.pump();
    expect(search.length, 2);
    expect(search.hasMore, isFalse);
    expect(search.error, isNull);
  });
  for (final change in [
    'publish',
    'remove',
    'folder',
    'extension',
    'extensionless',
    'text',
  ]) {
    testWidgets('discard old page and restart after $change', (tester) async {
      search.filterRoot('one');
      search.type('note');
      await tester.pump(wait);
      respond(more: true);
      await tester.pump();
      search.moreOrRetry();
      switch (change) {
        case 'publish':
          search.indexChanged();
        case 'remove':
          search.indexChanged(removedId: 'one');
        case 'folder':
          search.filterRoot('two');
        case 'extension':
          search.filterExtension('.TXT');
        case 'extensionless':
          search.filterExtension('');
        case 'text':
          search.type('new');
      }
      expect(search.length, 0);
      expect(search.hasMore, isFalse);
      respond();
      await tester.pump(wait);
      expect(calls.length, 3);
      expect(search.length, 0);
      final last = calls.last;
      expect(last.after, isNull);
      expect(
        last.scope.rootId,
        change == 'remove'
            ? null
            : change == 'folder'
            ? 'two'
            : 'one',
      );
      expect(
        last.scope.extension,
        change == 'extension'
            ? '.TXT'
            : change == 'extensionless'
            ? ''
            : null,
      );
      expect(last.scope.text, change == 'text' ? 'new' : 'note');
    });
  }
  testWidgets('disposal drops active errors and cancels delayed work', (
    tester,
  ) async {
    search.type('first');
    await tester.pump(wait);
    search.type('second');
    search.dispose();
    calls.single.reply.completeError(StateError('private'));
    await tester.pump(wait);
    expect(calls.length, 1);
    expect(search.error, isNull);
    expect(tester.takeException(), isNull);
  });
}
