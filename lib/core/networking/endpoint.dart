import 'dart:io';

/// Diagnostic scope deliberately narrower than many home networks.
class LanEndpoint {
  LanEndpoint._(this.address, this.port);
  final InternetAddress address;
  final int port;

  static InternetAddress privateAddress(String value) {
    if (value.length > 15) throw const FormatException();
    final ip = InternetAddress.tryParse(value);
    if (ip == null ||
        ip.type != InternetAddressType.IPv4 ||
        ip.address != value) {
      throw const FormatException();
    }
    final b = ip.rawAddress;
    if (!(b[0] == 10 ||
            (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
            (b[0] == 192 && b[1] == 168)) ||
        b[3] == 0 ||
        b[3] == 255) {
      throw const FormatException();
    }
    return ip;
  }

  factory LanEndpoint.parse(String input) {
    if (input.length > 21) throw const FormatException();
    final parts = input.split(':');
    if (parts.length != 2) throw const FormatException();
    final port = int.tryParse(parts.last);
    if (port == null || port < 1 || port > 65535 || '$port' != parts.last) {
      throw const FormatException();
    }
    return LanEndpoint._(privateAddress(parts.first), port);
  }

  factory LanEndpoint.loopback(int port) {
    if (port < 1 || port > 65535) throw const FormatException();
    return LanEndpoint._(InternetAddress.loopbackIPv4, port);
  }

  bool permits(InternetAddress other) {
    if (address.isLoopback) return other == InternetAddress.loopbackIPv4;
    if (other == address || other.type != InternetAddressType.IPv4) {
      return false;
    }
    final b = other.rawAddress;
    final a = address.rawAddress;
    return b[0] == a[0] &&
        b[1] == a[1] &&
        b[2] == a[2] &&
        b[3] > 0 &&
        b[3] < 255;
  }

  Future<NetworkInterface?> interface() async {
    final all = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: address.isLoopback,
    );
    return all.where((i) => i.addresses.contains(address)).firstOrNull;
  }
}
