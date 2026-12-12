import 'dart:typed_data';

/// Only a pristine store may return null. Concurrent writers must return
/// the winning record. Reads transfer ownership of a fresh buffer.
abstract interface class CredentialStore {
  Future<Uint8List?> read();
  Future<Uint8List> installIfAbsent(Uint8List candidate);
}

/// Diagnostic issuance must opt into a separate credential namespace.
abstract interface class SyntheticStore implements CredentialStore {}
