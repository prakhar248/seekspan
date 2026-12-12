import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:mdns_dart/mdns_dart.dart';

import '../endpoint.dart';

const serviceType = '_seekspan._tcp';
const _domain = '$serviceType.local';
const maxDatagram = 1400;
const lifetime = Duration(seconds: 15);

String ephemeralLabel() {
  final random = Random.secure();
  return 'ss-${List.generate(12, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
}

/// Only the complete four-record Seekspan profile is resolved. Never look
/// up an attacker-supplied hostname, or cache fragments awaiting resolution.
class DiscoveryRecords {
  DiscoveryRecords(this.label, this.local) {
    final zone = MDNSService(
      instance: label,
      service: serviceType,
      domain: 'local.',
      hostName: '$label.local.',
      port: local.port,
      ips: [local.address],
      txt: const ['v=1'],
    );
    final browse = DNSMessage.query(
      id: 0,
      name: zone.serviceAddr,
      type: DNSType.PTR,
    );
    query = browse.pack();
    final records = zone.records(browse.questions.single);
    advertisement = DNSMessage.response(
      id: 0,
      answers: [
        for (final r in records)
          switch (r) {
            PTRRecord() => PTRRecord(
              name: r.name,
              target: r.target,
              ttl: lifetime.inSeconds,
            ),
            SRVRecord() => SRVRecord(
              name: r.name,
              priority: r.priority,
              weight: r.weight,
              port: r.port,
              target: r.target,
              ttl: lifetime.inSeconds,
            ),
            ARecord() => ARecord(
              name: r.name,
              address: r.address,
              ttl: lifetime.inSeconds,
            ),
            TXTRecord() => TXTRecord(
              name: r.name,
              strings: r.strings,
              ttl: lifetime.inSeconds,
            ),
            _ => throw StateError('unsupported record'),
          },
      ],
    ).pack();
    goodbye = DNSMessage.response(
      id: 0,
      answers: [
        PTRRecord(name: zone.serviceAddr, target: zone.instanceAddr, ttl: 0),
      ],
    ).pack();
  }

  final String label;
  final LanEndpoint local;
  late final Uint8List advertisement, query, goodbye;
  static final _label = RegExp(r'^ss-[a-f0-9]{24}$');
  static final _version = RegExp(r'^v=([1-9][0-9]{0,2})$');

  DiscoveryEvent? resolve(Uint8List packet, InternetAddress from) {
    if (!local.permits(from) || packet.length > maxDatagram) return null;
    final m = DNSMessage.parse(packet);
    if (m == null ||
        m.header.id != 0 ||
        m.authority.isNotEmpty ||
        m.additional.isNotEmpty) {
      return null;
    }
    if (!m.header.isResponse) {
      if (m.header.flags != 0 ||
          m.questions.length != 1 ||
          m.answers.isNotEmpty) {
        return null;
      }
      final q = m.questions.single;
      return q.name == _domain &&
              q.type == DNSType.PTR &&
              q.classCode == DNSClass.IN
          ? const Browse()
          : null;
    }
    final records = m.answers;
    if (m.header.flags != (DNSFlags.QR | DNSFlags.AA) ||
        m.questions.isNotEmpty ||
        records.isEmpty ||
        records.length > 4 ||
        records.any((r) => r.classCode != DNSClass.IN)) {
      return null;
    }
    final ptr = records.whereType<PTRRecord>().firstOrNull;
    if (ptr == null || ptr.name != _domain) return null;
    final peer = ptr.target.split('.').first;
    if (peer == label ||
        !_label.hasMatch(peer) ||
        ptr.target != '$peer.$_domain') {
      return null;
    }
    if (ptr.ttl == 0 && records.length == 1) return Lost(peer, from);
    final service = records.whereType<SRVRecord>().firstOrNull;
    final host = records.whereType<ARecord>().firstOrNull;
    final txt = records.whereType<TXTRecord>().firstOrNull;
    if (service == null ||
        host == null ||
        txt == null ||
        txt.strings.length != 1 ||
        txt.name != ptr.target ||
        service.name != ptr.target ||
        service.target != '$peer.local' ||
        host.name != service.target ||
        host.address != from.address ||
        service.port == 0 ||
        records.any((r) => r.ttl == 0)) {
      return null;
    }
    final version = _version.firstMatch(txt.strings.single);
    if (version == null) return null;
    final ttl = records.fold(
      lifetime.inSeconds,
      (limit, r) => min(limit, r.ttl),
    );
    return Observation(
      peer,
      LanEndpoint.parse('${from.address}:${service.port}'),
      int.parse(version[1]!),
      Duration(seconds: ttl),
    );
  }
}

sealed class DiscoveryEvent {
  const DiscoveryEvent();
}

class Browse extends DiscoveryEvent {
  const Browse();
}

class Lost extends DiscoveryEvent {
  const Lost(this.label, this.from);
  final String label;
  final InternetAddress from;
}

class Observation extends DiscoveryEvent {
  const Observation(this.label, this.endpoint, this.version, this.ttl);
  final String label;
  final LanEndpoint endpoint;
  final int version;
  final Duration ttl;
  bool get compatible => version == 1;
}
