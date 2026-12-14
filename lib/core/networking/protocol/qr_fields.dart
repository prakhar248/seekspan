import 'dart:convert';
import 'dart:typed_data';

/// Canonical ASCII fields shared by the optical and protected messages.
String qrBase64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

Uint8List qrBytes(String field) {
  final bytes = base64Url.decode(base64Url.normalize(field));
  if (bytes.length != 32 || qrBase64(bytes) != field) {
    throw const FormatException();
  }
  return bytes;
}

final _name = RegExp(r'^[\p{L}\p{N}\p{M} ._()\-]+$', unicode: true);

String encodeLabel(String value) {
  final bytes = utf8.encode(value);
  if (bytes.length > 48 ||
      value.trim() != value ||
      !_name.hasMatch(value) ||
      !RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(value)) {
    throw const FormatException();
  }
  return qrBase64(bytes);
}

String decodeLabel(String field) {
  final name = utf8.decode(base64Url.decode(base64Url.normalize(field)));
  if (encodeLabel(name) != field) throw const FormatException();
  return name;
}

String deviceLabel(String value, String fallback) {
  try {
    encodeLabel(value);
    return value;
  } catch (_) {
    return fallback;
  }
}
