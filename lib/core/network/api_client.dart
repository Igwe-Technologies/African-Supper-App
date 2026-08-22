import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';

/// Thin wrapper around [http.Client] shared by every feature's data layer.
///
/// Centralizing this now means later sprints (auth headers, token
/// refresh, retry/backoff, request logging) only need to be implemented
/// once. No feature module should call `http.get`/`http.post` directly.
class ApiException implements Exception {
  final int? statusCode;
  final String message;

  ApiException(this.message, {this.statusCode});

  @override
  String toString() => 'ApiException($statusCode): $message';
}

class ApiClient {
  ApiClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  String? _accessToken;

  void setAccessToken(String? token) => _accessToken = token;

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

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    try {
      final response = await _client.get(_uri(path, query), headers: _headers);
      return _handleResponse(response);
    } catch (e) {
      if (kDebugMode) debugPrint('ApiClient.get error: $e');
      throw ApiException('Network error: unable to reach server');
    }
  }

  Future<dynamic> post(String path, {Map<String, dynamic>? body}) async {
    try {
      final response = await _client.post(
        _uri(path),
        headers: _headers,
        body: body != null ? jsonEncode(body) : null,
      );
      return _handleResponse(response);
    } catch (e) {
      if (kDebugMode) debugPrint('ApiClient.post error: $e');
      throw ApiException('Network error: unable to reach server');
    }
  }

  dynamic _handleResponse(http.Response response) {
    final status = response.statusCode;
    if (status >= 200 && status < 300) {
      if (response.body.isEmpty) return null;
      return jsonDecode(response.body);
    }
    String message = 'Request failed';
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map && decoded.containsKey('detail')) {
        message = decoded['detail'].toString();
      }
    } catch (_) {
      // response body wasn't JSON; keep default message
    }
    throw ApiException(message, statusCode: status);
  }
}
