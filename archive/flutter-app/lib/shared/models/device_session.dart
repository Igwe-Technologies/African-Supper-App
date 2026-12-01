/// Mirrors the backend's `DeviceSerializer` (apps/authentication/
/// serializers.py) - one row per logged-in device/client (US-2.4).
class DeviceSession {
  const DeviceSession({
    required this.id,
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    this.lastIp,
    this.lastSeenAt,
    required this.isRevoked,
    this.createdAt,
    required this.isCurrent,
  });

  final String id;
  final String deviceId;
  final String deviceName;
  final String platform;
  final String? lastIp;
  final DateTime? lastSeenAt;
  final bool isRevoked;
  final DateTime? createdAt;
  final bool isCurrent;

  factory DeviceSession.fromJson(Map<String, dynamic> json) {
    return DeviceSession(
      id: json['id']?.toString() ?? '',
      deviceId: json['device_id']?.toString() ?? '',
      deviceName: json['device_name']?.toString() ?? '',
      platform: json['platform']?.toString() ?? '',
      lastIp: json['last_ip'] as String?,
      lastSeenAt: json['last_seen_at'] != null
          ? DateTime.tryParse(json['last_seen_at'].toString())
          : null,
      isRevoked: json['is_revoked'] as bool? ?? false,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString())
          : null,
      isCurrent: json['is_current'] as bool? ?? false,
    );
  }
}
