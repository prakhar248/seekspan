// Standalone debug entry point. Only a local operator with access to the
// private app cache can provision the disposable certificate and endpoints.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:seekspan/core/database/database_service.dart';
import 'package:seekspan/core/networking/discovery/discovery.dart';
import 'package:seekspan/core/networking/endpoint.dart';
import 'package:seekspan/core/networking/protocol/diagnostic_http.dart';
import 'package:seekspan/core/networking/transport/diagnostic_transport.dart';
import 'package:seekspan/core/security/credentials/credential_store.dart';
import 'package:seekspan/core/security/credentials/platform_store.dart';
import 'package:seekspan/core/security/identity/identity.dart';
import 'package:seekspan/features/indexing/data/indexed_file_repository.dart';
import 'package:seekspan/features/indexing/data/indexed_root_repository.dart';
import 'package:seekspan/features/indexing/domain/indexed_file.dart';
import 'package:seekspan/features/indexing/domain/indexed_root.dart';
import 'package:seekspan/features/search/data/local_search_repository.dart';

class _Ephemeral implements SyntheticStore {
  Uint8List? _key;
  @override
  Future<Uint8List?> read() async =>
      _key == null ? null : Uint8List.fromList(_key!);
  @override
  Future<Uint8List> installIfAbsent(Uint8List candidate) async =>
      Uint8List.fromList(_key ??= Uint8List.fromList(candidate));
}

Future<void> main() async {
  if (!kDebugMode) return;
  WidgetsFlutterBinding.ensureInitialized();
  final status = ValueNotifier('Preparing isolated credentials');
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xff142438),
        child: Center(
          child: ValueListenableBuilder(
            valueListenable: status,
            builder: (_, value, _) => Text(
              'Seekspan diagnostic fixture\n$value',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xffffffff), fontSize: 18),
            ),
          ),
        ),
      ),
    ),
  );
  final cache = await getApplicationCacheDirectory();
  final command = File('${cache.path}/peer.in');
  final output = File('${cache.path}/peer.out');
  final pending = File('${cache.path}/peer.next');
  final nonce = requestId();
  final lab = _Lab();
  var quitting = false;
  final listener = AppLifecycleListener(
    onDetach: () {
      quitting = true;
      unawaited(lab.stop());
    },
  );
  Future<void> report(
    String state, [
    Map<String, Object?> values = const {},
  ]) async {
    status.value = state;
    await pending.writeAsString(
      jsonEncode({'session': nonce, 'state': state, ...values}),
    );
    await pending.rename(output.path);
  }

  try {
    final watch = Stopwatch()..start();
    const store = DiagnosticStore();
    final service = DeviceIdentityService(store);
    final identity = await service.initialize();
    final elapsed = watch.elapsedMicroseconds;
    await service.close();
    final cert = lab.certificate = await DiagnosticCertificate.issue(store);
    if (cert.identity.deviceId != identity.deviceId) {
      throw IdentityFailure.invalid;
    }
    await report('ready', {
      'id': identity.deviceId,
      'der': base64.encode(cert.der),
      'identityUs': elapsed,
    });
    while (!quitting && watch.elapsed < const Duration(minutes: 5)) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (!await command.exists()) continue;
      final input = await command.length() <= 4096
          ? await command.readAsString()
          : '';
      await command.delete();
      final args = input.trim().split(' ');
      if (args.length < 2 || args.first != nonce) continue;
      final action = args[1];
      try {
        switch (action) {
          case 'start':
            await lab.start(
              LanEndpoint.parse(args[2]),
              LanEndpoint.parse(args[3]),
              base64.decode(args[4]),
            );
          case 'ping':
            final samples = <List<int>>[];
            for (var i = 0; i < 3; i++) {
              final t = await lab.transport!.ping();
              samples.add([
                t.tcp.inMicroseconds,
                t.tls.inMicroseconds,
                t.roundTrip.inMicroseconds,
              ]);
            }
            await report('pong', {'us': samples, ...lab.snapshot});
            continue;
          case 'wrong':
            await lab.rejectMismatch(client: false);
          case 'wrong-client':
            await lab.rejectMismatch(client: true);
          case 'pause':
            await lab.discovery.stop();
          case 'restart':
            await lab.discovery.stop();
            await lab.discover();
          case 'inspect':
            break;
          case 'stop':
            await lab.stop();
          case 'local':
            await _localCheck(cache);
          case 'quit':
            quitting = true;
            await lab.stop();
          default:
            continue;
        }
        await report(action, lab.snapshot);
      } catch (e) {
        await report('failed', {
          'reason': e is Enum ? e.name : e.runtimeType.toString(),
          ...lab.snapshot,
        });
      }
    }
    if (!quitting) await report('expired');
  } catch (e) {
    await report('unavailable', {
      'reason': e is Enum ? e.name : e.runtimeType.toString(),
    });
  } finally {
    listener.dispose();
    await lab.stop();
    lab.certificate?.dispose();
  }
}

class _Lab {
  DiagnosticCertificate? certificate;
  DiagnosticTransport? transport;
  Uint8List? pin;
  final link = MdnsLink(
    multicast: (held) =>
        PlatformStore.channel.invokeMethod<void>(held ? 'acquire' : 'release'),
  );
  late final discovery = DiscoveryService(link);
  final clock = Stopwatch();
  Timer? poll;
  int? resolution;

  bool get found => discovery.observations.any(
    (p) =>
        p.compatible &&
        p.endpoint.address == transport?.remote.address &&
        p.endpoint.port == transport?.remote.port,
  );

  Map<String, Object?> get snapshot => {
    'listening': transport != null && !transport!.closed,
    'discovery': discovery.active,
    'deferred': link.deferredWrites,
    'issue': discovery.failure?.name,
    'resolved': found,
    'resolvedUs': resolution,
    'served': transport?.completedRequests,
    'incoming': transport?.incoming,
    'outgoing': transport?.outgoing,
  };

  Future<void> start(
    LanEndpoint local,
    LanEndpoint remote,
    Uint8List pin,
  ) async {
    await stop();
    this.pin = pin;
    final t = transport = DiagnosticTransport(local, remote, certificate!, pin);
    try {
      await t.listen();
    } catch (_) {
      await stop();
      rethrow;
    }
    await discover();
  }

  Future<void> discover() async {
    poll?.cancel();
    resolution = null;
    clock
      ..reset()
      ..start();
    final t = transport!;
    try {
      await discovery.start(t.local);
    } on DiscoveryFailure {
      return; // Manual endpoint remains available, and issue is visible.
    }
    poll = Timer.periodic(const Duration(milliseconds: 50), (timer) {
      if (found) resolution ??= clock.elapsedMicroseconds;
      if (t.closed || !discovery.active || resolution != null) timer.cancel();
    });
  }

  Future<void> rejectMismatch({required bool client}) async {
    final t = transport!;
    final wrong = await DiagnosticCertificate.issue(_Ephemeral());
    final c = DiagnosticTransport(
      t.local,
      t.remote,
      client ? wrong : certificate!,
      client ? pin! : wrong.der,
    );
    try {
      await c.ping();
      throw StateError('unexpected success');
    } on TransportFailure catch (e) {
      // A TLS 1.3 server can close before the client sees its fatal alert.
      if (e != TransportFailure.authentication &&
          !(client && e == TransportFailure.disconnected)) {
        rethrow;
      }
    } finally {
      await c.close();
      wrong.dispose();
    }
  }

  Future<void> stop() async {
    poll?.cancel();
    await discovery.stop();
    await transport?.close();
    transport = null;
    pin = null;
  }
}

/// Deliberately separate from the socket handler. Synthetic SQLite input
/// exercises the local write and query path with no user files or SAF grants.
Future<void> _localCheck(Directory cache) async {
  final dir = await cache.createTemp('local-check');
  try {
    final db = await DatabaseService.open(
      databasePath: '${dir.path}/fixture.db',
    );
    try {
      final root = await IndexedRootRepository(db).create(
        displayName: 'fixture',
        locator: 'fixture-root',
        platform: Platform.isAndroid
            ? IndexedPlatform.android
            : IndexedPlatform.windows,
        createdAt: DateTime.now(),
      );
      await IndexedFileRepository(db).insert(
        root.id,
        IndexedFileMetadata(
          name: 'canary.txt',
          extension: 'txt',
          locator: 'opaque',
          indexedAt: DateTime.now(),
        ),
      );
      final hits = await LocalSearchRepository(db).search('CANARY');
      if (hits.results.single.name != 'canary.txt') {
        throw StateError('local check');
      }
    } finally {
      await db.close();
    }
  } finally {
    await dir.delete(recursive: true);
  }
}
