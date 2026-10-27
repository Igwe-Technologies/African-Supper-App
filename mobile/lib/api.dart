import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';

class ApiException implements Exception {
  final String message;
  ApiException(this.message);
  @override
  String toString() => message;
}

/// Tokens stay in memory and are cleared on logout. Never log credentials.
class SankofaApi {
  static const base = String.fromEnvironment('API_BASE_URL');
  final HttpClient _http = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  final String deviceId = List.generate(24, (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  String? _access;
  String? _refresh;
  Future<void>? _refreshing;

  Future<dynamic> request(String path, {String method = 'GET', Map<String, dynamic>? data, bool retry = true}) async {
    final uri = Uri.tryParse('$base$path');
    final local = uri != null && kDebugMode && ['localhost', '127.0.0.1', '10.0.2.2'].contains(uri.host);
    if (uri == null || uri.host.isEmpty || (uri.scheme != 'https' && !local)) {
      throw ApiException('A secure server connection must be configured for this build.');
    }
    try {
      final req = await _http.openUrl(method, uri).timeout(const Duration(seconds: 20));
      req.headers.contentType = ContentType.json;
      if (_access != null && path != 'auth/token/refresh/' && path != 'auth/login/' && path != 'auth/register/' && path != 'auth/register/verify/') req.headers.set('Authorization', 'Bearer $_access');
      if (data != null) req.write(jsonEncode(data));
      final res = await req.close().timeout(const Duration(seconds: 20));
      final text = await utf8.decoder.bind(res).join().timeout(const Duration(seconds: 20));
      dynamic result;
      try { result = text.isEmpty ? null : jsonDecode(text); } catch (_) { result = null; }
      if (res.statusCode == 401 && retry && _refresh != null && path != 'auth/token/refresh/') {
        _refreshing ??= _rotate();
        try { await _refreshing; } finally { _refreshing = null; }
        return request(path, method: method, data: data, retry: false);
      }
      if (res.statusCode >= 400) {
        throw ApiException(result is Map ? '${result['detail'] ?? 'Request could not be completed.'}' : 'Server unavailable. Please retry.');
      }
      return result;
    } on ApiException { rethrow; } catch (_) { throw ApiException('Connection failed. Check your internet and try again.'); }
  }
  Future<void> _rotate() async {
    try {
      final data = await request('auth/token/refresh/', method: 'POST', data: {'refresh': _refresh}, retry: false);
      _access = data['access']; _refresh = data['refresh'];
    } catch (_) { clear(); throw ApiException('Your session ended. Please sign in again.'); }
  }
  Future<void> login(String phone, String password) async {
    final data = await request('auth/login/', method: 'POST', data: {'phone_number': phone, 'password': password, 'device_id': deviceId, 'platform': Platform.isIOS ? 'ios' : 'android'});
    _access = data['access']; _refresh = data['refresh'];
  }
  Future<void> register(String phone, String code, String password) async {
    final data = await request('auth/register/verify/', method: 'POST', data: {'phone_number': phone, 'code': code, 'password': password, 'device_id': deviceId, 'platform': Platform.isIOS ? 'ios' : 'android'});
    _access = data['access']; _refresh = data['refresh'];
  }
  Future<void> logout() async {
    try { if (_refresh != null) await request('auth/logout/', method: 'POST', data: {'refresh': _refresh}, retry: false); }
    finally { clear(); }
  }
  void clear() { _access = null; _refresh = null; }
}
