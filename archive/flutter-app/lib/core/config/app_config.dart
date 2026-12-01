import 'package:flutter/foundation.dart';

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

  /// Explicit override, e.g.:
  /// flutter build web --dart-define=API_BASE_URL=https://api.example.com
  static const String _explicitApiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
  );

  /// Resolved API base URL.
  ///
  /// On native platforms (Android/iOS), falls back to localhost - correct
  /// for an emulator/simulator talking to a locally-run backend.
  ///
  /// On Web, `127.0.0.1` is WRONG whenever the app itself isn't also
  /// served from `127.0.0.1` (e.g. this sandbox's preview, which serves
  /// the Flutter web build from one public host/port and the Django
  /// backend from another) - the browser would try to reach the *viewer's
  /// own machine* on port 8000 and hang until the request times out,
  /// which is exactly what made the splash screen look stuck forever.
  /// Instead, derive the backend origin from the page's own origin: this
  /// sandbox exposes every service as `<port>-<sandbox-id>.<domain>`, so
  /// swapping the leading port number for `8000` (the backend's port)
  /// yields the correct backend origin without hardcoding a sandbox ID
  /// that changes every session.
  static String get apiBaseUrl {
    if (_explicitApiBaseUrl.isNotEmpty) return _explicitApiBaseUrl;
    if (kIsWeb) {
      final derived = _deriveWebApiBaseUrl();
      if (derived != null) return derived;
    }
    return 'http://127.0.0.1:8000/api/v1';
  }

  static String? _deriveWebApiBaseUrl() {
    try {
      final uri = Uri.base;
      final portPrefixMatch = RegExp(r'^\d+-(.+)$').firstMatch(uri.host);
      if (portPrefixMatch != null) {
        // e.g. "5060-il4mfmpcjiq2g94393ws0-3844e1b6.sandbox.novita.ai"
        // -> "8000-il4mfmpcjiq2g94393ws0-3844e1b6.sandbox.novita.ai"
        final backendHost = '8000-${portPrefixMatch.group(1)}';
        return '${uri.scheme}://$backendHost/api/v1';
      }
      // Same-origin fallback (e.g. app and API served from the same host,
      // just different ports, such as plain localhost:5060 -> :8000).
      if (uri.host.isNotEmpty &&
          uri.host != 'localhost' &&
          uri.host != '127.0.0.1') {
        return '${uri.scheme}://${uri.host}:8000/api/v1';
      }
    } catch (_) {
      // Uri.base can throw in non-browser test environments; fall through.
    }
    return null;
  }

  static const String apiVersion = 'v1';

  /// Origin (scheme://host[:port]) the API is served from, with the
  /// `/api/v1` suffix stripped - needed for endpoints mounted outside
  /// the versioned REST namespace, such as the WebSocket route
  /// `ws/messaging/` (see config/asgi.py on the backend).
  static String get apiOrigin {
    final base = apiBaseUrl;
    const suffix = '/api/v1';
    return base.endsWith(suffix)
        ? base.substring(0, base.length - suffix.length)
        : base;
  }

  /// Full WebSocket URL for the real-time messaging socket, including
  /// the caller's current JWT access token as a query parameter (the
  /// only practical way to authenticate a WebSocket handshake from a
  /// browser/Flutter web client - see apps.messaging.middleware on the
  /// backend for the server-side half of this contract).
  static String wsMessagingUrl(String accessToken) {
    final origin = apiOrigin;
    final wsOrigin = origin.startsWith('https://')
        ? 'wss://${origin.substring('https://'.length)}'
        : origin.startsWith('http://')
        ? 'ws://${origin.substring('http://'.length)}'
        : origin;
    return '$wsOrigin/ws/messaging/?token=$accessToken';
  }
}
