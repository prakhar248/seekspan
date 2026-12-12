import 'dart:typed_data';

import 'package:seekspan/core/security/credentials/credential_store.dart';

class MemoryStore implements SyntheticStore {
  Uint8List? record;
  int writes = 0;
  bool fail = false;
  bool interrupt = false;

  @override
  Future<Uint8List?> read() async {
    if (fail) throw StateError('private failure');
    return record == null ? null : Uint8List.fromList(record!);
  }

  @override
  Future<Uint8List> installIfAbsent(Uint8List candidate) async {
    if (record == null) {
      writes++;
      record = Uint8List.fromList(candidate);
    }
    if (interrupt) throw StateError('reply lost');
    return Uint8List.fromList(record!);
  }
}
