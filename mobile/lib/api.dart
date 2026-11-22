import 'dart:async';
import 'dart:convert';
import 'session_store.dart';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:uuid/uuid.dart';

typedef Json = Map<String, dynamic>;
Json obj(dynamic value) => value is Map ? Map<String, dynamic>.from(value) : {};
List<Json> rows(dynamic value) =>
    (value is List ? value : obj(value)['results'] ?? [])
        .map<Json>((v) => obj(v))
        .toList();

class ApiException implements Exception {
  ApiException(this.message, [this.status]);
  final String message;
  final int? status;
  @override
  String toString() => message;
}

/// Access tokens and private responses stay in memory. Refresh credentials
/// are persisted through the injected session store. Never follow untrusted links.
class SankofaApi extends ChangeNotifier {
  SankofaApi({String? baseUrl, http.Client? client, SessionStore? sessionStore})
      : baseUrl = baseUrl ?? const String.fromEnvironment('API_BASE_URL'),
        _client = client ?? http.Client(),
        _store = sessionStore ?? MemorySessionStore();
  final String baseUrl;
  final http.Client _client;
  String deviceId = const Uuid().v4();
  final SessionStore _store;
  Future<void> _storageQueue = Future.value();
  bool _profileSetupPending = false;
  bool get profileSetupPending => _profileSetupPending;

  Future<void> finishProfileSetup() async {
    final generation = _sessionGeneration;
    _profileSetupPending = false;
    try {
      await _saveSession();
    } catch (_) {
      if (generation == _sessionGeneration) _profileSetupPending = true;
      rethrow;
    }
    if (generation == _sessionGeneration) notifyListeners();
  }
  String get _storageKey => 'sankofa.session.v1.${resolve("")}';

  Future<void> _saveSession() {
    final value = _refresh == null ? null : jsonEncode({
      "refresh": _refresh, "device_id": deviceId,
      if (_profileSetupPending) "profile_setup_pending": true,
      if (_refreshRequestId != null) "refresh_request_id": _refreshRequestId,
    });
    final operation = _storageQueue.then((_) => value == null
        ? _store.delete(_storageKey) : _store.write(_storageKey, value));
    _storageQueue = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> restoreSession() async {
    if (signedIn) return;
    final generation = _sessionGeneration;
    final saved = await _store.read(_storageKey);
    if (generation != _sessionGeneration || saved == null) return;
    try {
      final data = obj(jsonDecode(saved));
      if (data["refresh"] is! String || (data["refresh"] as String).isEmpty ||
          data["device_id"] is! String || (data["device_id"] as String).isEmpty) {
        throw const FormatException();
      }
      _profileSetupPending = data["profile_setup_pending"] == true;
      _refresh = data["refresh"];
      deviceId = data["device_id"];
      _refreshRequestId = data["refresh_request_id"] is String ? data["refresh_request_id"] : null;
    } on FormatException {
      await clear();
      return;
    }
    try {
      await _rotate();
      final profile = obj(await request("auth/me/"));
      if (generation != _sessionGeneration) return;
      me = profile;
      notifyListeners();
    } on ApiException catch (e) {
      if (generation != _sessionGeneration) return;
      _access = null;
      if ([400, 401, 403].contains(e.status)) {
        await clear();
        return;
      }
      rethrow; // Keep the saved credential when offline or the server is asleep.
    }
  }
  String? _access, _refresh, _refreshRequestId;
  Future<void>? _refreshing;
  int _sessionGeneration = 0;
  Json me = {};
  List<Json> countries = [];
  bool get signedIn => _access != null && me.isNotEmpty;
  String get userId => '${me['id'] ?? ''}';
  Json get device => {
        'device_id': deviceId,
        'device_name': 'Sankofa Connect',
        'platform': kIsWeb
            ? 'web'
            : defaultTargetPlatform == TargetPlatform.iOS
                ? 'ios'
                : 'android'
      };
  Uri resolve(String path) {
    final base = Uri.tryParse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/');
    final local = base != null &&
        kDebugMode &&
        ['localhost', '127.0.0.1', '10.0.2.2'].contains(base.host);
    if (base == null ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        (base.scheme != 'https' && !(local && base.scheme == 'http')))
      throw ApiException(
          'A secure server URL must be configured for this build.');
    final uri = base.resolve(path);
    if (uri.origin != base.origin ||
        !uri.path.startsWith(base.path) ||
        uri.userInfo.isNotEmpty)
      throw ApiException('Unsafe resource address returned by the server.');
    return uri;
  }

  String errorText(dynamic data) {
    if (data is Map)
      return data.entries
          .where((e) => e.key != 'code')
          .map((e) => ['detail', 'non_field_errors'].contains(e.key)
              ? errorText(e.value)
              : '${e.key.toString().replaceAll('_', ' ')}: ${errorText(e.value)}')
          .join('\n');
    if (data is List) return data.map(errorText).join(' ');
    return data?.toString() ?? 'Request could not be completed.';
  }

  static const transientStatus = {502, 503, 504};

  Future<http.Response> _transmit(
    http.BaseRequest Function() build,
    http.BaseRequest initially,
    Duration timeout, {
    required bool retryRead,
    required bool Function() stillCurrent,
  }) async {
    Future<http.Response> deliver(http.BaseRequest request, Duration deadline) async {
      final stream = await _client.send(request).timeout(deadline);
      return http.Response.fromStream(stream).timeout(deadline);
    }

    http.Response? first;
    try {
      first = await deliver(initially, timeout);
      if (!retryRead || !transientStatus.contains(first.statusCode)) return first;
    } on TimeoutException {
      if (!retryRead) rethrow;
    } on http.ClientException {
      if (!retryRead) rethrow;
    }
    final delaySeconds = int.tryParse(first?.headers['retry-after'] ?? '') ?? 1;
    await Future<void>.delayed(Duration(seconds: delaySeconds.clamp(1, 4).toInt()));
    if (!stillCurrent()) throw ApiException('Your session changed. Please sign in again.');
    return deliver(build(), const Duration(seconds: 65));
  }

  Future<http.Response> _send(String path, http.BaseRequest Function(Uri) make,
      {bool auth = true, bool retry = true, Duration requestTimeout = const Duration(seconds: 45)}) async {
    final generation = _sessionGeneration;
    final sentAccess = _access;
    final uri = resolve(path);
    http.BaseRequest build() {
      final request = make(uri)..followRedirects = false;
      request.headers['Accept'] = 'application/json';
      if (auth && sentAccess != null) request.headers['Authorization'] = 'Bearer $sentAccess';
      return request;
    }
    final request = build();
    try {
      final response = await _transmit(
        build, request, requestTimeout,
        retryRead: retry && const {'GET', 'HEAD'}.contains(request.method),
        stillCurrent: () => !auth || generation == _sessionGeneration,
      );
      if (auth && generation != _sessionGeneration) {
        throw ApiException("Your session changed. Please sign in again.");
      }
      if (response.statusCode == 401 && auth && retry && _refresh != null) {
        if (sentAccess != _access) {
          return _send(path, make, auth: auth, retry: false, requestTimeout: requestTimeout);
        }
        _refreshing ??= _rotate();
        try {
          await _refreshing;
        } finally {
          _refreshing = null;
        }
        if (generation != _sessionGeneration) throw ApiException("Your session ended.");
        return _send(path, make, auth: auth, retry: false, requestTimeout: requestTimeout);
      }
      if (response.statusCode == 401 && auth) await clear();
      if (response.statusCode >= 300) {
        dynamic data;
        try {
          data = jsonDecode(utf8.decode(response.bodyBytes));
        } catch (_) {}
        throw ApiException(
            data == null
                ? 'Sankofa Connect is temporarily unavailable. Try again shortly.'
                : errorText(data),
            response.statusCode);
      }
      return response;
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw ApiException('Sankofa Connect took too long to respond. Try again in a moment.');
    } on http.ClientException {
      throw ApiException('Sankofa Connect could not be reached. Try again in a moment.');
    } catch (_) {
      throw ApiException('Could not complete the request. Try again in a moment.');
    }
  }

  Future<dynamic> request(String path,
      {String method = 'GET',
      Json? data,
      bool auth = true,
      bool retry = true,
      Duration responseTimeout = const Duration(seconds: 45)}) async {
    final response = await _send(path, (uri) {
      final r = http.Request(method, uri);
      r.headers['Content-Type'] = 'application/json';
      if (data != null) r.body = jsonEncode(data);
      return r;
    }, auth: auth, retry: retry, requestTimeout: responseTimeout);
    if (response.body.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      throw ApiException('Unexpected server response.');
    }
  }

  Future<void> _rotate() async {
    final generation = _sessionGeneration;
    try {
      _refreshRequestId ??= const Uuid().v4();
      await _saveSession(); // Persist before sending; reuse after a lost response or restart.
      if (generation != _sessionGeneration) throw ApiException('Your session ended.');
      final data = await request('auth/token/refresh/',
          method: 'POST',
          data: {'refresh': _refresh, 'request_id': _refreshRequestId},
          auth: false,
          retry: false, responseTimeout: const Duration(seconds: 70));
      if (generation != _sessionGeneration)
        throw ApiException('Your session ended.');
      _access = data['access'];
      _refresh = data['refresh'];
      _refreshRequestId = null;
      await _saveSession();
    } on ApiException catch (e) {
      if (generation == _sessionGeneration && [400, 401, 403].contains(e.status)) await clear();
      rethrow;
    }
  }

  Future<void> authenticate(String path, Json fields, {bool newAccount = false}) async {
    final data = await request(path,
        method: 'POST', data: {...fields, ...device}, auth: false);
    _sessionGeneration++;
    final generation = _sessionGeneration;
    _access = data['access'];
    _refresh = data['refresh'];
    _refreshRequestId = null;
    _profileSetupPending = newAccount;
    try {
      await _saveSession();
      if (generation != _sessionGeneration) throw ApiException('Your session ended.');
      final profile = obj(await request('auth/me/'));
      if (generation != _sessionGeneration) return;
      me = profile;
    } catch (_) {
      if (generation == _sessionGeneration) await clear();
      rethrow;
    }
    notifyListeners();
  }

  Future<void> logout() async {
    try {
      if (_refresh != null)
        await request('auth/logout/',
            method: 'POST', data: {'refresh': _refresh}, retry: false);
    } finally {
      await clear();
    }
  }

  Future<void> clear() {
    _sessionGeneration++;
    _access = null;
    _refresh = null;
    _refreshRequestId = null;
    _profileSetupPending = false;
    me = {};
    countries = [];
    final deleted = _saveSession();
    notifyListeners();
    return deleted;
  }

  Future<List<Json>> allCountries() async {
    if (countries.isNotEmpty) return countries;
    String? next = 'countries/';
    final found = <Json>[];
    while (next != null) {
      final data = await request(next);
      found.addAll(rows(data));
      next = obj(data)['next'];
    }
    return countries = found;
  }

  String currency(dynamic id) {
    for (final c in countries) {
      final cur = obj(c['default_currency']);
      if (cur['id'] == id) return '${cur['code']}';
    }
    return 'Currency unavailable';
  }

  Future<dynamic> upload(String path, Uint8List bytes, String name, String mime,
      {String field = 'file', Json fields = const {}, Duration responseTimeout = const Duration(seconds: 30)}) async {
    final response = await _send(
        path,
        (uri) => http.MultipartRequest('POST', uri)
          ..fields.addAll(fields.map((k, v) => MapEntry(k, '$v')))
          ..files.add(http.MultipartFile.fromBytes(field, bytes,
              filename: name, contentType: MediaType.parse(mime))),
        requestTimeout: responseTimeout);
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  Future<Uri> messagingSocket() async {
    await request('auth/me/'); // Refresh expired access before the handshake.
    if (!signedIn) throw ApiException('Please sign in again.');
    final base = resolve('');
    return base.replace(
        scheme: base.scheme == 'https' ? 'wss' : 'ws',
        path: '/ws/messaging/',
        queryParameters: {'token': _access!},
        fragment: '');
  }

  Future<Uint8List> download(String path) async =>
      (await _send(path, (uri) => http.Request('GET', uri))).bodyBytes;
  @override
  void dispose() {
    _client.close();
    super.dispose();
  }
}
