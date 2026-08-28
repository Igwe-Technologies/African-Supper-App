import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Secure, persistent storage for JWT access/refresh tokens.
///
/// Uses platform Keystore/Keychain on Android/iOS/macOS and an
/// encrypted browser storage backend on Web (flutter_secure_storage_web)
/// - see /docs/security.md "securely store authentication tokens".
/// Never use `shared_preferences` for tokens: it stores plaintext.
class TokenStorage {
  TokenStorage({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions(encryptedSharedPreferences: true),
          );

  static const _accessKey = 'sankofa_access_token';
  static const _refreshKey = 'sankofa_refresh_token';
  static const _deviceIdKey = 'sankofa_device_id';

  final FlutterSecureStorage _storage;

  Future<void> saveTokens({required String access, required String refresh}) async {
    await _storage.write(key: _accessKey, value: access);
    await _storage.write(key: _refreshKey, value: refresh);
  }

  Future<String?> readAccessToken() => _storage.read(key: _accessKey);

  Future<String?> readRefreshToken() => _storage.read(key: _refreshKey);

  Future<void> clearTokens() async {
    await _storage.delete(key: _accessKey);
    await _storage.delete(key: _refreshKey);
  }

  /// A stable per-install identifier sent to the backend as `device_id`
  /// on every auth call that issues a session (US-2.4). Generated once
  /// and persisted so re-logins on the same install reuse the same
  /// `Device` row instead of accumulating duplicates.
  Future<String> readOrCreateDeviceId() async {
    final existing = await _storage.read(key: _deviceIdKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final generated = _generateDeviceId();
    await _storage.write(key: _deviceIdKey, value: generated);
    return generated;
  }

  String _generateDeviceId() {
    final random =
        DateTime.now().microsecondsSinceEpoch.toString() +
        (DateTime.now().hashCode).toString();
    return 'device-$random';
  }
}
