import 'dart:convert';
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

/// Tokens and private responses are memory-only. Never follow untrusted links.
class SankofaApi extends ChangeNotifier {
  SankofaApi({String? baseUrl, http.Client? client})
      : baseUrl = baseUrl ?? const String.fromEnvironment('API_BASE_URL'),
        _client = client ?? http.Client();
  final String baseUrl;
  final http.Client _client;
  final String deviceId = const Uuid().v4();
  String? _access, _refresh;
  Future<void>? _refreshing;
  int _sessionGeneration = 0;
  Json me = {};
  List<Json> countries = [];
  bool get signedIn => _access != null;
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

  Future<http.Response> _send(String path, http.BaseRequest Function(Uri) make,
      {bool auth = true, bool retry = true}) async {
    final generation = _sessionGeneration;
    final request = make(resolve(path))..followRedirects = false;
    request.headers['Accept'] = 'application/json';
    if (auth && _access != null)
      request.headers['Authorization'] = 'Bearer $_access';
    try {
      final response = await http.Response.fromStream(
              await _client.send(request).timeout(const Duration(seconds: 30)))
          .timeout(const Duration(seconds: 60));
      if (auth && generation != _sessionGeneration) {
        throw ApiException("Your session changed. Please sign in again.");
      }
      if (response.statusCode == 401 && auth && retry && _refresh != null) {
        _refreshing ??= _rotate();
        try {
          await _refreshing;
        } finally {
          _refreshing = null;
        }
        return _send(path, make, auth: auth, retry: false);
      }
      if (response.statusCode == 401 && auth) clear();
      if (response.statusCode >= 300) {
        dynamic data;
        try {
          data = jsonDecode(utf8.decode(response.bodyBytes));
        } catch (_) {}
        throw ApiException(
            data == null
                ? 'Server unavailable. Please retry.'
                : errorText(data),
            response.statusCode);
      }
      return response;
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException(
          'Connection interrupted. Check your connection before retrying.');
    }
  }

  Future<dynamic> request(String path,
      {String method = 'GET',
      Json? data,
      bool auth = true,
      bool retry = true}) async {
    final response = await _send(path, (uri) {
      final r = http.Request(method, uri);
      r.headers['Content-Type'] = 'application/json';
      if (data != null) r.body = jsonEncode(data);
      return r;
    }, auth: auth, retry: retry);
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
      final data = await request('auth/token/refresh/',
          method: 'POST',
          data: {'refresh': _refresh},
          auth: false,
          retry: false);
      if (generation != _sessionGeneration)
        throw ApiException('Your session ended.');
      _access = data['access'];
      _refresh = data['refresh'];
    } on ApiException catch (e) {
      if ([400, 401, 403].contains(e.status)) clear();
      rethrow;
    }
  }

  Future<void> authenticate(String path, Json fields) async {
    final data = await request(path,
        method: 'POST', data: {...fields, ...device}, auth: false);
    _access = data['access'];
    _refresh = data['refresh'];
    try {
      me = obj(await request('auth/me/'));
    } catch (_) {
      clear();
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
      clear();
    }
  }

  void clear() {
    _sessionGeneration++;
    _access = null;
    _refresh = null;
    me = {};
    countries = [];
    notifyListeners();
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
      {String field = 'file', Json fields = const {}}) async {
    final response = await _send(
        path,
        (uri) => http.MultipartRequest('POST', uri)
          ..fields.addAll(fields.map((k, v) => MapEntry(k, '$v')))
          ..files.add(http.MultipartFile.fromBytes(field, bytes,
              filename: name, contentType: MediaType.parse(mime))));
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
