import 'package:flutter/services.dart';

enum EchoConnection { offline, wifi, mobile, roaming, unknown }

class EchoDeviceStatus {
  const EchoDeviceStatus(this.connection, this.restricted, this.freeBytes);
  final EchoConnection connection;
  final bool restricted;
  final int? freeBytes;

  static const _channel = MethodChannel('echo/device');

  static Future<EchoDeviceStatus> read() async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>('status');
      if (result != null) {
        return EchoDeviceStatus(
          EchoConnection.values.firstWhere(
            (type) => type.name == result['network'],
            orElse: () => EchoConnection.unknown,
          ),
          result['restricted'] == true,
          result['free_bytes'] as int?,
        );
      }
    } on PlatformException {
      // Devices without this information must not start automatic downloads.
    } on MissingPluginException {
      // Explicit downloads still work on other supported platforms.
    }
    return const EchoDeviceStatus(EchoConnection.unknown, false, null);
  }
}
