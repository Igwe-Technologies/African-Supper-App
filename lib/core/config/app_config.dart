/// Central place for build-time / environment configuration.
///
/// Values here should never contain secrets. The API base URL is
/// overridable at build time via `--dart-define=API_BASE_URL=...` so the
/// same codebase can point at local dev, staging, or production backends
/// without code changes. This mirrors the backend's `.env`-driven config
/// philosophy - no hardcoded environment-specific values in source.
class AppConfig {
  AppConfig._();

  static const String appName = 'Sankofa Connect';

  /// Falls back to localhost for sandbox/dev preview. Override with:
  /// flutter build web --dart-define=API_BASE_URL=https://api.example.com
  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000/api/v1',
  );

  static const String apiVersion = 'v1';
}
