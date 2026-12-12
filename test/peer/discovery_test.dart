import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mdns_dart/mdns_dart.dart';
import 'package:seekspan/core/networking/discovery/discovery.dart';
import 'package:seekspan/core/networking/discovery/records.dart';
import 'package:seekspan/core/networking/endpoint.dart';

class _Link implements DiscoveryLink {
  final sent = <Uint8List>[];
  late void Function(Uint8List, InternetAddress) receive;
  late void Function(DiscoveryFailure) fail;
  bool unavailable = false;
  int closed = 0;
  Completer<void>? opening;
  @override
  Future<void> open(
    LanEndpoint local,
    void Function(Uint8List, InternetAddress) onData,
    void Function(DiscoveryFailure) onError,
  ) async {
    receive = onData;
    fail = onError;
    if (unavailable) throw DiscoveryFailure.unavailable;
    await opening?.future;
  }

  @override
  void send(Uint8List bytes) => sent.add(bytes);
  @override
  Future<void> close() async {
    closed++;
  }
}

void main() {
  final local = LanEndpoint.parse('192.168.10.11:9876');
  final other = LanEndpoint.parse('192.168.10.12:8080');
  final peer = DiscoveryRecords(ephemeralLabel(), other);
  late Duration elapsed;
  late DiscoveryService service;
  late _Link link;
  setUp(() {
    elapsed = Duration.zero;
    link = _Link();
    service = DiscoveryService(link, elapsed: () => elapsed);
    addTearDown(service.stop);
  });

  test(
    'explicit advertisement and browse, no stable identifier or metadata',
    () async {
      expect(link.sent, isEmpty);
      await service.start(local);
      final records = DNSMessage.parse(link.sent.first)!.answers;
      final name = records.whereType<PTRRecord>().single.target;
      expect(name, matches(r'^ss-[0-9a-f]{24}\._seekspan\._tcp\.local$'));
      expect(records, hasLength(4));
      expect(
        records.whereType<SRVRecord>().single.target,
        '${name.split('.').first}.local',
      );
      expect(records.whereType<TXTRecord>().single.strings, ['v=1']);
      expect(
        records.whereType<ARecord>().single.address,
        local.address.address,
      );
      expect(peer.resolve(link.sent.last, local.address), isA<Browse>());
      expect(peer.resolve(link.sent.first, local.address), isA<Observation>());
      await service.stop();
      expect(peer.resolve(link.sent.last, local.address), isA<Lost>());
    },
  );

  test('duplicate responses, address change and stale goodbye affect only observations', () async {
    await service.start(local);
    link.receive(peer.advertisement, other.address);
    link.receive(peer.advertisement, other.address);
    expect(service.observations.single.endpoint.port, 8080);
    final moved = DiscoveryRecords(
      peer.label,
      LanEndpoint.parse('192.168.10.13:1234'),
    );
    link.receive(moved.advertisement, moved.local.address);
    link.receive(peer.goodbye, other.address);
    expect(service.observations.single.endpoint.port, 1234);
    link.receive(moved.goodbye, moved.local.address);
    expect(service.observations, isEmpty);
    expect(link.sent, hasLength(2));
  });

  test('refresh survives a missed query and bounds query responses', () async {
    await service.start(local);
    elapsed = const Duration(seconds: 5);
    service.refresh();
    expect(link.sent, hasLength(4));
    expect(link.sent[2], link.sent[0]);
    expect(link.sent[3], link.sent[1]);
    elapsed += const Duration(seconds: 1);
    for (int i = 0; i < 200; i++) {
      link.receive(peer.query, other.address);
    }
    expect(link.sent, hasLength(5));
  });

  test(
    'silent peers expire, repeat observations refresh only their lease',
    () async {
      await service.start(local);
      link.receive(peer.advertisement, other.address);
      elapsed = lifetime - const Duration(seconds: 1);
      link.receive(peer.advertisement, other.address);
      elapsed += const Duration(seconds: 1);
      expect(service.observations, hasLength(1));
      elapsed += lifetime;
      expect(service.observations, isEmpty);
    },
  );

  test(
    'self, spoofed source, unrelated subnet and malformed packets are ignored',
    () async {
      await service.start(local);
      final label = DNSMessage.parse(link.sent.first)!.answers
          .whereType<PTRRecord>()
          .single
          .target
          .split('.')
          .first;
      link.receive(link.sent.first, local.address);
      link.receive(DiscoveryRecords(label, other).advertisement, other.address);
      link.receive(peer.advertisement, InternetAddress('192.168.10.15'));
      final off = DiscoveryRecords(
        peer.label,
        LanEndpoint.parse('10.0.0.1:1234'),
      );
      link.receive(off.advertisement, off.local.address);
      for (final bytes in [
        Uint8List(0),
        Uint8List(1401),
        peer.advertisement.sublist(0, 27),
        DNSMessage.response(
          id: 0,
          answers: [PTRRecord(name: '_seekspan._tcp.local', target: 'bad')],
        ).pack(),
      ]) {
        link.receive(bytes, other.address);
      }
      expect(service.observations, isEmpty);
    },
  );

  test(
    'TXT is strictly versioned, unsupported peers stay incompatible',
    () async {
      await service.start(local);
      final records = DNSMessage.parse(peer.advertisement)!.answers;
      final name = records.whereType<TXTRecord>().single.name;
      void inject(List<String> txt) {
        link.receive(
          DNSMessage.response(
            id: 0,
            answers: [
              ...records.where((r) => r is! TXTRecord),
              TXTRecord(name: name, strings: txt),
            ],
          ).pack(),
          other.address,
        );
      }

      inject(['v=1', 'secret=value']);
      inject(['v=0']);
      inject(['v=-1']);
      inject(['v=1000']);
      expect(service.observations, isEmpty);
      inject(['v=2']);
      expect(service.observations.single.compatible, isFalse);
      expect(service.observations.single.version, 2);
    },
  );

  test('cache stays bounded across unrelated labels', () async {
    await service.start(local);
    for (int i = 0; i < 100; i++) {
      link.receive(
        DiscoveryRecords(
          'ss-${i.toString().padLeft(24, '0')}',
          other,
        ).advertisement,
        other.address,
      );
    }
    expect(service.observations, hasLength(32));
    expect(service.observations.first.label, endsWith('68'));
    expect(() => service.observations.clear(), throwsUnsupportedError);
  });

  test('stop and restart change label and discard late callbacks', () async {
    await service.start(local);
    await expectLater(service.start(local), throwsA(DiscoveryFailure.busy));
    final stale = link.receive;
    final failed = link.fail;
    await Future.wait([service.stop(), service.stop()]);
    expect(link.closed, 1);
    await service.start(local);
    expect(link.sent.first, isNot(link.sent[3]));
    stale(peer.advertisement, other.address);
    failed(DiscoveryFailure.socket);
    expect(service.observations, isEmpty);
    expect(service.active, isTrue);
    link.fail(DiscoveryFailure.networkChanged);
    await service.stop();
    expect(service.failure, DiscoveryFailure.networkChanged);
    expect(link.closed, 2);
  });

  test('stop during open never advertises', () async {
    link.opening = Completer<void>();
    final starting = expectLater(
      service.start(local),
      throwsA(DiscoveryFailure.unavailable),
    );
    final stopping = service.stop();
    link.opening!.complete();
    await starting;
    await stopping;
    expect(link.sent, isEmpty);
    expect(link.closed, 1);
  });

  test(
    'network failure cleans up partial start and permits manual retry',
    () async {
      link.unavailable = true;
      await expectLater(
        service.start(local),
        throwsA(DiscoveryFailure.unavailable),
      );
      expect(service.active, isFalse);
      expect(link.closed, 1);
      link.unavailable = false;
      await service.start(local);
      expect(service.failure, isNull);
    },
  );

  test('manual entry is canonical private IPv4 and same /24 only', () {
    for (final s in [
      '0.0.0.0:443',
      '10.0.0.255:80',
      '127.0.0.1:22',
      'public:80',
      '1.2.3.4:80',
      '10.01.0.1:3',
      '[::1]:1',
      '172.32.1.1:5',
      '192.168.0.1:0001',
      '10.0.1.2:65536',
      '10.0.1.2:0',
      '10.0.1.1:5/path',
      '10.0.1.1: 5',
    ]) {
      expect(() => LanEndpoint.parse(s), throwsFormatException, reason: s);
    }
    expect(local.permits(other.address), isTrue);
    expect(local.permits(local.address), isFalse);
    expect(local.permits(InternetAddress('192.168.11.12')), isFalse);
    expect(LanEndpoint.parse('172.31.1.1:65535').port, 65535);
  });
}
