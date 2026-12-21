import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pointycastle/digests/sha256.dart';
import 'package:seekspan/core/networking/protocol/diagnostic_http.dart';
import 'package:seekspan/core/networking/protocol/retrieval.dart';
import 'package:seekspan/core/networking/protocol/search_message.dart';
import 'package:seekspan/core/networking/transport/diagnostic_transport.dart';
import 'package:seekspan/features/search/application/federated_search_coordinator.dart';
import 'package:seekspan/features/transfers/application/transfer_coordinator.dart';
import 'package:seekspan/features/transfers/data/transfer_storage.dart';
import 'package:seekspan/features/transfers/presentation/transfers_screen.dart';

class _Sink implements TransferStorage {
  String mode = '';
  final sha = SHA256Digest();
  bool failClose = false;
  int commits = 0, closes = 0, maxChunk = 0;
  @override
  Future<bool> stage(String name, int size) async {
    sha.reset();
    if (mode == 'space') throw FileFailure.storage;
    return mode != 'cancel';
  }

  @override
  Future<void> write(Uint8List bytes) async {
    if (mode == 'write') throw FileFailure.storage;
    if (maxChunk < bytes.length) maxChunk = bytes.length;
    sha.update(bytes, 0, bytes.length);
  }

  @override
  Future<Uint8List> digest() async {
    final out = Uint8List(32);
    sha.doFinal(out, 0);
    return out;
  }

  @override
  Future<bool> pick() async => mode != 'picker';
  @override
  Future<void> publish() async {
    if (mode == 'save') throw FileFailure.storage;
    commits++;
    if (mode == 'lostReply') throw FileFailure.storage;
  }

  @override
  Future<void> close() async {
    closes++;
    if (failClose) throw FileFailure.storage;
  }

  @override
  Future<void> open(Map<String, Object?> observation) =>
      throw UnimplementedError();
  @override
  Future<Uint8List> read(int count) => throw UnimplementedError();
}

void main() {
  final bytes = Uint8List(transferChunk * 2 + 5)..[0] = 10;
  final digest = SHA256Digest().process(bytes);
  final row = ResultView.remote(
    SourcePage('a', 'Test device'),
    SearchHit(
      'b' * 32,
      'demo.txt',
      bytes.length,
      1,
      SearchRequest('demo'),
      reference: 'c' * 32,
    ),
  );
  late _Sink sink;
  late TransferCoordinator transfers;
  Completer<void>? paused;
  setUp(() {
    paused = null;
    sink = _Sink();
    transfers = TransferCoordinator(() => sink, (
      _,
      id,
      _,
      cancel,
      receiver,
    ) async {
      await receiver.add(
        fileHeader(sink.mode == 'uuid' ? requestId() : id, bytes.length),
      );
      await receiver.add(bytes);
      await paused?.future;
      if (cancel.cancelled) throw FileFailure.interrupted;
      if (sink.mode == 'missing') return;
      await receiver.add(sink.mode == 'checksum' ? Uint8List(32) : digest);
      if (sink.mode == 'extra') await receiver.add(Uint8List(1));
    });
    addTearDown(transfers.close);
  });
  test(
    '8 GiB includes the full trailer without allocating a payload',
    () async {
      final id = requestId();
      const boundary = 8589934592;
      expect(maxFileBytes, boundary);
      final header = fileHeader(id, boundary);
      expect(ascii.decode(header), contains('Content-Length: 8589934624\r\n'));
      final frame = FileReceiver(id, boundary, (_) async => fail('no payload'));
      await frame.add(header);
      expect(frame.finish, throwsA(FileFailure.framing));
      for (final bad in [-1, boundary + 1]) {
        expect(
          () => FileReceiver(id, bad, (_) async {}),
          throwsA(FileFailure.framing),
        );
      }
    },
  );
  test(
    'saving fences cancellation and lost replies never imply success',
    () async {
      transfers.addListener(() {
        final s = transfers.sessions.first;
        if (s.phase == TransferPhase.saving) transfers.cancel(s);
      });
      await transfers.download(row);
      expect(transfers.sessions.first.phase, TransferPhase.completed);
      sink.mode = 'lostReply';
      await transfers.download(row);
      expect(sink.commits, 2);
      expect(transfers.sessions.first.phase, TransferPhase.failed);
      expect(transfers.busy, isFalse);
    },
  );
  test('cleanup errors remain visible without undoing a saved copy', () async {
    sink.failClose = true;
    for (final mode in ['write', '']) {
      sink.mode = mode;
      await transfers.download(row);
      final session = transfers.sessions.first;
      expect(session.cleanupUnconfirmed, isTrue);
      expect(
        session.phase,
        mode == 'write' ? TransferPhase.failed : TransferPhase.completed,
      );
      expect(transfers.busy, isFalse);
    }
    expect(sink.commits, 1);
  });
  test('transport causes survive local cleanup without publishing', () async {
    for (final entry in {
      TransportFailure.timeout: TransferFailure.timeout,
      TransportFailure.disconnected: TransferFailure.disconnected,
      TransportFailure.closed: TransferFailure.shutdown,
      TransportFailure.authentication: TransferFailure.authorizationCheck,
      TransportFailure.protocol: TransferFailure.protocol,
    }.entries) {
      final controller = TransferCoordinator(() => sink, (_, _, _, _, _) async {
        throw entry.key;
      });
      await controller.download(row);
      expect(controller.sessions.single.failure, entry.value);
      expect(controller.busy, isFalse);
      await controller.close();
    }
    expect(sink.commits, 0);
    expect(sink.closes, 5);
  });
  test(
    'shutdown during download prevents publication and waits for cleanup',
    () async {
      final entered = Completer<void>();
      var cancelled = false;
      final controller = TransferCoordinator(() => sink, (
        _,
        id,
        _,
        token,
        receiver,
      ) async {
        await receiver.add(fileHeader(id, bytes.length));
        await receiver.add(bytes);
        entered.complete();
        await Future<void>.delayed(Duration.zero);
        cancelled = token.cancelled;
        await receiver.add(digest);
      });
      final op = controller.download(row);
      await entered.future;
      await controller.close();
      await op;
      expect(cancelled, isTrue);
      expect(controller.sessions.single.failure, TransferFailure.shutdown);
      expect(sink.commits, 0);
      expect(sink.closes, 1);
    },
  );
  test('unsafe path components and reserved names', () {
    for (final name in [
      '..',
      '.',
      '../x',
      r'C:\file',
      'file:ads',
      'name/part',
      'name ',
      'file.',
      'PRN.doc',
      'com¹.txt',
      'LPT9',
      'aux .txt',
      'NUL',
      'x\u202eexe',
      'A' * 256,
      '星' * 100,
    ]) {
      expect(safeDownloadName(name), isFalse, reason: name);
    }
    expect(safeDownloadName('星 1.txt'), isTrue);
  });
  test(
    'strict completion at all split offsets, including zero bytes',
    () async {
      final id = requestId();
      final data = Uint8List.fromList([
        ...fileHeader(id, 0),
        ...SHA256Digest().process(Uint8List(0)),
      ]);
      for (var i = 0; i <= data.length; i++) {
        final frame = FileReceiver(id, 0, (_) async => fail('no content'));
        await frame.add(data.sublist(0, i));
        if (i < data.length) expect(frame.finish, throwsA(FileFailure.framing));
        await frame.add(data.sublist(i));
        expect(frame.finish(), data.sublist(data.length - 32));
      }
      expect(
        () => fileHeader(id, maxFileBytes + 1),
        throwsA(FileFailure.framing),
      );
    },
  );
  for (final mode in [
    'uuid',
    'missing',
    'checksum',
    'extra',
    'write',
    'save',
    'space',
    'picker',
    'cancel',
  ]) {
    test('$mode prevents commit and releases slot', () async {
      sink.mode = mode;
      await transfers.download(row);
      expect(sink.commits, 0);
      expect(sink.closes, 1);
      expect(transfers.busy, isFalse);
      expect(
        transfers.sessions.first.phase,
        ['picker', 'cancel'].contains(mode)
            ? TransferPhase.cancelled
            : TransferPhase.failed,
      );
      expect(transfers.sessions.first.failure, switch (mode) {
        'space' || 'write' => TransferFailure.destinationWrite,
        'save' => TransferFailure.publication,
        'checksum' => TransferFailure.integrity,
        'picker' || 'cancel' => null,
        _ => TransferFailure.protocol,
      });
      expect(sink.maxChunk, lessThanOrEqualTo(transferChunk));
    });
  }
  for (final mobile in [true, false]) {
    testWidgets(
      'progress, cancel, retry, verification and publication mobile=$mobile',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = mobile
            ? const Size(340, 760)
            : const Size(1280, 860);
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final phases = <TransferPhase>{};
        transfers.addListener(() => phases.add(transfers.sessions.first.phase));
        await t.pumpWidget(
          MaterialApp(
            theme: mobile ? ThemeData.dark() : ThemeData.light(),
            home: Scaffold(body: TransfersScreen(transfers: transfers)),
          ),
        );
        paused = Completer<void>();
        final first = transfers.download(row);
        await t.pump();
        await transfers.download(row);
        expect(transfers.sessions, hasLength(1));
        expect(transfers.sessions.single.bytes, bytes.length);
        expect(find.text('Downloading'), findsOneWidget);
        expect(find.bySemanticsLabel('Download progress'), findsOneWidget);
        await t.tap(find.text('Cancel'));
        await t.pump();
        expect(find.textContaining('Cancelling'), findsOneWidget);
        paused!.complete();
        await first;
        await t.pump();
        expect(find.text('Cancelled'), findsOneWidget);
        await t.tap(find.text('Retry download'));
        await t.pumpAndSettle();
        expect(
          phases,
          containsAll([TransferPhase.verifying, TransferPhase.saving]),
        );
        expect(find.textContaining('Verified and saved'), findsOneWidget);
        expect(sink.commits, 1);
        expect(t.takeException(), isNull);
      },
    );
  }
}
