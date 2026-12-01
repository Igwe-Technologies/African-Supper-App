import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';

/// Thin wrapper around [http.Client] shared by every feature's data layer.
///
/// Centralizing this means auth headers, token refresh, retry/backoff,
/// and request logging only need to be implemented once. No feature
/// module should call `http.get`/`http.post` directly.
class ApiException implements Exception {
  final int? statusCode;
  final String message;
  final String? code;
  final Map<String, dynamic>? errors;

  ApiException(this.message, {this.statusCode, this.code, this.errors});

  @override
  String toString() => 'ApiException($statusCode, $code): $message';
}

/// Signature for a callback that attempts to obtain a fresh access token
/// (typically by exchanging the stored refresh token). Returns the new
/// access token on success, or `null` if refresh failed (e.g. refresh
/// token itself expired/blacklisted) - in which case the caller should
/// treat the session as logged out.
typedef TokenRefresher = Future<String?> Function();

/// Called when a request fails even after a refresh attempt (or when no
/// refresher is registered) with a 401 - signals "the session is dead,
/// force logout" to whoever owns auth state (AuthProvider).
typedef UnauthorizedHandler = void Function();

class ApiClient {
  ApiClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  String? _accessToken;
  TokenRefresher? _tokenRefresher;
  UnauthorizedHandler? _onUnauthorized;

  void setAccessToken(String? token) => _accessToken = token;

  /// Current access token, if any - used by services that need to
  /// authenticate a connection outside the normal request/response
  /// cycle (e.g. [ChatSocketService]'s WebSocket handshake, which
  /// can't rely on [_headers] since it isn't an HTTP request made
  /// through this client).
  String? get accessToken => _accessToken;

  /// Wired up once by AuthProvider at app start so ApiClient can
  /// transparently refresh an expired access token on a 401 without
  /// every feature's repository needing to know about auth internals.
  void setTokenRefresher(TokenRefresher? refresher) =>
      _tokenRefresher = refresher;

  void setUnauthorizedHandler(UnauthorizedHandler? handler) =>
      _onUnauthorized = handler;

  Uri _uri(String path, [Map<String, dynamic>? query]) {
    final base = AppConfig.apiBaseUrl;
    final normalizedPath = path.startsWith('/') ? path.substring(1) : path;
    return Uri.parse(
      '$base/$normalizedPath',
    ).replace(queryParameters: query?.map((k, v) => MapEntry(k, v.toString())));
  }

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    if (_accessToken != null) 'Authorization': 'Bearer $_accessToken',
  };

  /// Every request is bounded by this timeout so a slow/unreachable
  /// server (e.g. a wrong host derivation, or a backend that's down)
  /// fails fast with a clear error instead of leaving the UI (e.g. the
  /// splash screen while `AuthProvider.bootstrap()` awaits `/auth/me/`)
  /// spinning indefinitely.
  static const Duration _timeout = Duration(seconds: 12);

  Future<dynamic> get(
    String path, {
    Map<String, dynamic>? query,
    bool authRequired = true,
  }) {
    return _sendWithRetry(
      () => _client.get(_uri(path, query), headers: _headers).timeout(_timeout),
      authRequired: authRequired,
    );
  }

  Future<dynamic> post(
    String path, {
    Map<String, dynamic>? body,
    bool authRequired = true,
  }) {
    return _sendWithRetry(
      () => _client
          .post(
            _uri(path),
            headers: _headers,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(_timeout),
      authRequired: authRequired,
    );
  }

  Future<dynamic> patch(
    String path, {
    Map<String, dynamic>? body,
    bool authRequired = true,
  }) {
    return _sendWithRetry(
      () => _client
          .patch(
            _uri(path),
            headers: _headers,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(_timeout),
      authRequired: authRequired,
    );
  }

  Future<dynamic> delete(
    String path, {
    Map<String, dynamic>? body,
    bool authRequired = true,
  }) {
    return _sendWithRetry(
      () => _client
          .delete(
            _uri(path),
            headers: _headers,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(_timeout),
      authRequired: authRequired,
    );
  }

  /// Multipart upload (used for avatar upload). Bypasses the JSON
  /// `_headers`/`_sendWithRetry` JSON-body path since multipart requests
  /// build their own body/content-type.
  Future<dynamic> uploadFile(
    String path, {
    required String fieldName,
    required List<int> bytes,
    required String filename,
    Map<String, String>? fields,
  }) async {
    final request = http.MultipartRequest('POST', _uri(path));
    if (_accessToken != null) {
      request.headers['Authorization'] = 'Bearer $_accessToken';
    }
    if (fields != null) request.fields.addAll(fields);
    request.files.add(
      http.MultipartFile.fromBytes(fieldName, bytes, filename: filename),
    );

    http.StreamedResponse streamed;
    try {
      streamed = await _client.send(request).timeout(_timeout);
    } catch (e) {
      if (kDebugMode) debugPrint('ApiClient upload error: $e');
      throw ApiException('Network error: unable to reach server');
    }
    final response = await http.Response.fromStream(streamed);
    return _handleResponse(response);
  }

  /// Sends a request; on a 401 (and only if `authRequired`, i.e. this
  /// wasn't an intentionally-anonymous call like login/register), tries
  /// once to refresh the access token and replays the request. If
  /// refresh isn't possible or also fails, notifies [_onUnauthorized]
  /// (AuthProvider clears state and routes to the welcome screen).
  Future<dynamic> _sendWithRetry(
    Future<http.Response> Function() send, {
    required bool authRequired,
  }) async {
    http.Response response;
    try {
      response = await send();
    } catch (e) {
      if (kDebugMode) debugPrint('ApiClient request error: $e');
      throw ApiException('Network error: unable to reach server');
    }

    if (response.statusCode == 401 && authRequired && _tokenRefresher != null) {
      final refreshed = await _tokenRefresher!.call();
      if (refreshed != null) {
        _accessToken = refreshed;
        try {
          response = await send();
        } catch (e) {
          if (kDebugMode) debugPrint('ApiClient retry error: $e');
          throw ApiException('Network error: unable to reach server');
        }
      } else {
        _onUnauthorized?.call();
      }
    } else if (response.statusCode == 401 && authRequired) {
      _onUnauthorized?.call();
    }

    return _handleResponse(response);
  }

  dynamic _handleResponse(http.Response response) {
    final status = response.statusCode;
    if (status >= 200 && status < 300) {
      if (response.body.isEmpty) return null;
      return jsonDecode(response.body);
    }
    String message = 'Request failed';
    String? code;
    Map<String, dynamic>? errors;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map) {
        if (decoded['detail'] != null) message = decoded['detail'].toString();
        if (decoded['code'] != null) code = decoded['code'].toString();
        if (decoded['errors'] is Map) {
          errors = Map<String, dynamic>.from(decoded['errors'] as Map);
        }
      }
    } catch (_) {
      // response body wasn't JSON; keep default message
    }
    throw ApiException(message, statusCode: status, code: code, errors: errors);
  }
}
