import 'dart:async';
import 'dart:convert';
import 'session_store.dart';
import 'socket_transport.dart';
import 'echo_brand.g.dart';
import 'storage/local_files.dart';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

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
  bool get isConnectionIssue =>
      this is ApiConnectionException ||
      SankofaApi.transientStatus.contains(status);
  @override
  String toString() => message;
}

class ApiConnectionException extends ApiException {
  ApiConnectionException(super.message);
}

class _UploadRequest extends http.MultipartRequest {
  _UploadRequest(Uri uri, this.progress) : super('POST', uri);
  final ValueChanged<double?>? progress;

  @override
  http.ByteStream finalize() {
    final length = contentLength;
    final chunks = super.finalize();
    if (progress == null || kIsWeb || length <= 0) return chunks;
    var transferred = 0;
    var reported = 0.0;
    return http.ByteStream(chunks.map((chunk) {
      transferred += chunk.length;
      final value = (transferred / length).clamp(0.0, 1.0).toDouble();
      if (value - reported >= .025 || value == 1) {
        reported = value;
        progress!(value);
      }
      return chunk;
    }));
  }
}

/// Access tokens stay in memory. Saved credentials use the secure session store.
class SankofaApi extends ChangeNotifier {
  bool dataSaver = false;
  bool autoplay = true;
  SankofaApi(
      {String? baseUrl,
      http.Client? client,
      SessionStore? sessionStore,
      this.enableOffline = false})
      : baseUrl = baseUrl ?? const String.fromEnvironment('API_BASE_URL'),
        _client = client ?? http.Client(),
        _store = sessionStore ?? MemorySessionStore();
  final String baseUrl;
  final http.Client _client;
  final bool enableOffline;
  LocalFiles? _local;
  String? _offlineKey;
  Future<void>? _restoring;
  final _downloads = <String, Future<Uint8List>>{};
  Future<void> _downloadIndexQueue = Future.value();
  Future<void> _feedWrites = Future.value();
  static const feedMaxAge = Duration(hours: 24);
  final inboxChanges = StreamController<void>.broadcast();
  bool get canOpenOffline => _offlineKey != null && me['id'] is String;
  String get _snapshotKey => '$_storageKey.offline';

  void _useOffline(Json snapshot) {
    _offlineKey = snapshot['key'] as String;
    _local ??= LocalFiles('$_storageKey.$_offlineKey');
  }

  Future<void> _saveOfflineIdentity() async {
    if (!enableOffline || !signedIn) return;
    final snapshot = {
      'key': _offlineKey ?? const Uuid().v4(),
      'id': userId,
      'device_id': deviceId
    };
    _useOffline(snapshot);
    final operation = _storageQueue
        .then((_) => _store.write(_snapshotKey, jsonEncode(snapshot)));
    _storageQueue = operation.catchError((Object _) {});
    try {
      await operation;
    } catch (_) {
      // A failed optional cache write cannot interrupt sign-in.
    }
  }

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
    final value = _refresh == null
        ? null
        : jsonEncode({
            "refresh": _refresh,
            "device_id": deviceId,
            if (_profileSetupPending) "profile_setup_pending": true,
            if (_refreshRequestId != null)
              "refresh_request_id": _refreshRequestId,
          });
    final operation = _storageQueue.then((_) => value == null
        ? _store.delete(_storageKey)
        : _store.write(_storageKey, value));
    _storageQueue = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> restoreSession() =>
      _restoring ??= _restoreSession().whenComplete(() {
        _restoring = null;
      });

  Future<void> _restoreSession() async {
    if (signedIn) return;
    final generation = _sessionGeneration;
    final saved = await _store.read(_storageKey);
    if (generation != _sessionGeneration || saved == null) return;
    try {
      final data = obj(jsonDecode(saved));
      if (data["refresh"] is! String ||
          (data["refresh"] as String).isEmpty ||
          data["device_id"] is! String ||
          (data["device_id"] as String).isEmpty) {
        throw const FormatException();
      }
      _profileSetupPending = data["profile_setup_pending"] == true;
      _refresh = data["refresh"];
      deviceId = data["device_id"];
      _refreshRequestId = data["refresh_request_id"] is String
          ? data["refresh_request_id"]
          : null;
      if (enableOffline) {
        try {
          final snapshot =
              obj(jsonDecode(await _store.read(_snapshotKey) ?? '{}'));
          if (generation != _sessionGeneration) return;
          if (snapshot['device_id'] == deviceId &&
              snapshot['id'] is String &&
              snapshot['key'] is String) {
            _useOffline(snapshot);
            me = {'id': snapshot['id']};
            notifyListeners();
          }
        } catch (_) {
          // Older installations and unavailable storage still use online restore.
        }
      }
    } on FormatException {
      await clear();
      return;
    }
    try {
      final snapshot = await _rotate(includeUser: true);
      final profile = snapshot ?? obj(await request("auth/me/"));
      if (generation != _sessionGeneration) return;
      if (canOpenOffline && profile['id'] != userId) {
        await clear();
        return;
      }
      me = profile;
      notifyListeners();
      await _saveOfflineIdentity();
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
  Future<Json?>? _refreshing;
  int _sessionGeneration = 0;
  final conversationDrafts = <String, Json>{};
  Json me = {};
  List<Json> countries = [];
  bool get signedIn => _access != null && me.isNotEmpty;
  bool get hasPendingSession => !signedIn && _refresh != null;
  String get userId => '${me['id'] ?? ''}';
  Json get device => {
        'device_id': deviceId,
        'device_name': EchoBrand.name,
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
    if (data is Map && data['errors'] is Map) return errorText(data['errors']);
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
    required bool allowRetry,
    required bool Function() stillCurrent,
    ValueChanged<double?>? receiveProgress,
  }) async {
    Future<http.Response> deliver(
        http.BaseRequest request, Duration deadline) async {
      final response = await _client.send(request).timeout(deadline);
      if (receiveProgress == null || kIsWeb || response.statusCode != 200) {
        return http.Response.fromStream(response).timeout(deadline);
      }
      final length = response.contentLength;
      var transferred = 0;
      var reported = 0.0;
      final stream = response.stream.map((chunk) {
        transferred += chunk.length;
        if (stillCurrent() && length != null && length > 0) {
          final value = (transferred / length).clamp(0.0, 1.0).toDouble();
          if (value - reported >= .025 || value == 1) {
            reported = value;
            receiveProgress(value);
          }
        }
        return chunk;
      });
      return http.Response.fromStream(http.StreamedResponse(
        stream,
        response.statusCode,
        headers: response.headers,
        request: response.request,
        contentLength: length,
      )).timeout(deadline);
    }

    http.Response? first;
    try {
      first = await deliver(initially, timeout);
      if (!allowRetry || !transientStatus.contains(first.statusCode))
        return first;
    } on TimeoutException {
      if (!allowRetry) rethrow;
    } on http.ClientException {
      if (!allowRetry) rethrow;
    }
    final delaySeconds = int.tryParse(first?.headers['retry-after'] ?? '') ?? 1;
    await Future<void>.delayed(
        Duration(seconds: delaySeconds.clamp(1, 4).toInt()));
    if (!stillCurrent())
      throw ApiException('Your session changed. Please sign in again.');
    return deliver(build(), const Duration(seconds: 65));
  }

  Future<http.Response> _send(String path, http.BaseRequest Function(Uri) make,
      {bool auth = true,
      bool retry = true,
      bool replayable = false,
      Duration requestTimeout = const Duration(seconds: 45),
      ValueChanged<double?>? receiveProgress}) async {
    if (auth && _access == null && canOpenOffline) {
      throw ApiConnectionException(
          'Reconnecting. Downloaded items are available on this phone.');
    }
    final generation = _sessionGeneration;
    final sentAccess = _access;
    final uri = resolve(path);
    http.BaseRequest build() {
      final request = make(uri)..followRedirects = false;
      request.headers['Accept'] = 'application/json';
      if (auth && sentAccess != null)
        request.headers['Authorization'] = 'Bearer $sentAccess';
      return request;
    }

    final request = build();
    try {
      final response = await _transmit(
        build,
        request,
        requestTimeout,
        allowRetry: replayable ||
            (retry && const {'GET', 'HEAD'}.contains(request.method)),
        stillCurrent: () => generation == _sessionGeneration,
        receiveProgress: receiveProgress,
      );
      if (auth && generation != _sessionGeneration) {
        throw ApiException("Your session changed. Please sign in again.");
      }
      if (response.statusCode == 401 && auth && retry && _refresh != null) {
        if (sentAccess != _access) {
          return _send(path, make,
              auth: auth,
              retry: false,
              requestTimeout: requestTimeout,
              receiveProgress: receiveProgress);
        }
        _refreshing ??= _rotate();
        try {
          await _refreshing;
        } finally {
          _refreshing = null;
        }
        if (generation != _sessionGeneration)
          throw ApiException("Your session ended.");
        return _send(path, make,
            auth: auth,
            retry: false,
            requestTimeout: requestTimeout,
            receiveProgress: receiveProgress);
      }
      if (response.statusCode == 401 && auth) await clear();
      if (response.statusCode >= 300) {
        dynamic data;
        try {
          data = jsonDecode(utf8.decode(response.bodyBytes));
        } catch (_) {}
        throw ApiException(
            data == null
                ? '${EchoBrand.name} is temporarily unavailable. Try again shortly.'
                : errorText(data),
            response.statusCode);
      }
      return response;
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw ApiConnectionException(
          '${EchoBrand.name} took too long to respond. Try again in a moment.');
    } on http.ClientException {
      throw ApiConnectionException(
          '${EchoBrand.name} could not be reached. Try again in a moment.');
    } catch (_) {
      throw ApiException(
          'Could not complete the request. Try again in a moment.');
    }
  }

  Future<dynamic> request(String path,
      {String method = 'GET',
      Json? data,
      bool auth = true,
      bool retry = true,
      bool replayable = false,
      Duration responseTimeout = const Duration(seconds: 45)}) async {
    final response = await _send(path, (uri) {
      final r = http.Request(method, uri);
      r.headers['Content-Type'] = 'application/json';
      if (data != null) r.body = jsonEncode(data);
      return r;
    },
        auth: auth,
        retry: retry,
        replayable: replayable,
        requestTimeout: responseTimeout);
    if (response.body.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      throw ApiException('Unexpected server response.');
    }
  }

  Json? _sessionUser(dynamic response) {
    final user = obj(obj(response)['user']);
    return user['id'] is String && user['capabilities'] is Map ? user : null;
  }

  void _readTokens(Json data) {
    final access = data['access'];
    final refresh = data['refresh'];
    if (access is! String ||
        access.isEmpty ||
        refresh is! String ||
        refresh.isEmpty) {
      throw ApiConnectionException(
          'The server response was incomplete. Please try again.');
    }
    _access = access;
    _refresh = refresh;
    _refreshRequestId = null;
  }

  Future<Json?> _rotate({bool includeUser = false}) async {
    final generation = _sessionGeneration;
    try {
      _refreshRequestId ??= const Uuid().v4();
      await _saveSession();
      if (generation != _sessionGeneration)
        throw ApiException("Your session ended.");
      final data = obj(await request('auth/token/refresh/',
          method: 'POST',
          data: {
            'refresh': _refresh,
            'request_id': _refreshRequestId,
            if (includeUser) 'include_user': true,
          },
          auth: false,
          retry: false,
          replayable: true,
          responseTimeout: const Duration(seconds: 60)));
      if (generation != _sessionGeneration)
        throw ApiException("Your session ended.");
      _readTokens(data);
      await _saveSession();
      return _sessionUser(data);
    } on ApiException catch (e) {
      if (generation == _sessionGeneration &&
          [400, 401, 403].contains(e.status)) await clear();
      rethrow;
    }
  }

  Future<void> warmUp() async {
    try {
      await request('health/',
          method: 'HEAD',
          auth: false,
          retry: false,
          responseTimeout: const Duration(seconds: 25));
    } catch (_) {
      // Warming the server is optional and must not block or change the form.
    }
  }

  Future<void> authenticate(String path, Json fields,
      {bool newAccount = false}) async {
    final started = _sessionGeneration;
    final register = newAccount && fields['request_id'] is String;
    final data = obj(await request(path,
        method: 'POST',
        data: {...fields, ...device},
        auth: false,
        replayable: register,
        responseTimeout: const Duration(seconds: 60)));
    if (started != _sessionGeneration)
      throw ApiException('Your session ended.');
    _readTokens(data);
    final generation = ++_sessionGeneration;
    conversationDrafts.clear();
    _profileSetupPending = newAccount;
    try {
      await _saveSession();
    } catch (_) {
      if (generation == _sessionGeneration) await clear();
      rethrow;
    }
    if (generation != _sessionGeneration)
      throw ApiException('Your session ended.');
    // The new server includes the authorized account snapshot with its tokens.
    // Older servers only need the profile call after the credentials are saved.
    final profile = _sessionUser(data) ?? obj(await request('auth/me/'));
    if (generation != _sessionGeneration)
      throw ApiException('Your session ended.');
    if (profile['id'] is! String) {
      throw ApiConnectionException(
          'The account details are taking longer to load. Please try again.');
    }
    me = profile;
    notifyListeners();
    await _saveOfflineIdentity();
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
    conversationDrafts.clear();
    final local = _local;
    _local = null;
    _offlineKey = null;
    _downloads.clear();
    _access = null;
    _refresh = null;
    _refreshRequestId = null;
    _profileSetupPending = false;
    me = {};
    countries = [];
    final deleted = _saveSession();
    final cleared = enableOffline
        ? _storageQueue.then((_) => _store.delete(_snapshotKey))
        : deleted;
    _storageQueue = cleared.catchError((Object _) {});
    notifyListeners();
    return Future.wait<void>([
      deleted,
      cleared,
      if (local != null) local.purge().catchError((Object _) {})
    ]).then<void>((_) {});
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
      {String field = 'file',
      Json fields = const {},
      Uint8List? videoCover,
      ValueChanged<double?>? onProgress,
      Duration responseTimeout = const Duration(seconds: 30)}) async {
    final response = await _send(
        path,
        (uri) => _UploadRequest(uri, onProgress)
          ..fields.addAll(fields.map((k, v) => MapEntry(k, '$v')))
          ..files.add(http.MultipartFile.fromBytes(field, bytes,
              filename: name, contentType: MediaType.parse(mime)))
          ..files.addAll([
            if (videoCover != null)
              http.MultipartFile.fromBytes('cover', videoCover,
                  filename: 'cover.jpg',
                  contentType: MediaType('image', 'jpeg')),
          ]),
        requestTimeout: responseTimeout);
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  Future<Uri> messagingSocket() async => socketAddress('messaging');

  WebSocketChannel openSocket(String service) =>
      connectEchoSocket(_socketEndpoint(service), _access!,
          allowHeader: obj(me['features'])['socket_auth_header'] == true);

  Uri socketAddress(String service) =>
      _socketEndpoint(service).replace(queryParameters: {'token': _access!});

  Uri _socketEndpoint(String service) {
    if (!signedIn)
      throw ApiConnectionException('Connecting to ${EchoBrand.name}.');

    final base = resolve('');
    return base.replace(
        scheme: base.scheme == 'https' ? 'wss' : 'ws',
        path: '/ws/$service/',
        query: '',
        fragment: '');
  }

  String _birthdayGiftKey(String intent) =>
      '$_storageKey.birthday-gift.$userId.$intent';

  /// Persist the request ID before charging. A lost reply can be retried after reopening.
  Future<String> birthdayGiftRequestId(String intent) {
    if (!signedIn) throw ApiConnectionException('Sign in to use your wallet.');
    final generation = _sessionGeneration;
    final storageKey = _birthdayGiftKey(intent);
    final next = _storageQueue.then((_) async {
      final saved = await _store.read(storageKey);
      final id = saved ?? const Uuid().v4();
      if (saved == null) await _store.write(storageKey, id);
      if (generation != _sessionGeneration)
        throw ApiConnectionException('Your session has changed.');
      return id;
    });
    _storageQueue = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> clearBirthdayGiftRequest(String intent, String id) async {
    final storageKey = _birthdayGiftKey(intent);
    final next = _storageQueue.then((_) async {
      if (await _store.read(storageKey) == id) await _store.delete(storageKey);
    });
    _storageQueue = next.catchError((Object _) {});
    await _storageQueue;
  }

  Future<Uint8List> download(String path,
          {Duration timeout = const Duration(seconds: 45),
          ValueChanged<double?>? onProgress}) async =>
      (await _send(path, (uri) => http.Request('GET', uri),
              requestTimeout: timeout, receiveProgress: onProgress))
          .bodyBytes;

  /// Only public Echo media is eligible for temporary offline access.
  /// Downloadable copies always use [download] and a fresh authorization check.
  Future<Uint8List?> savedCommunityMedia(String path) async {
    final local = _local;
    final result = await local
        ?.read('feed', resolve(path).toString(), maxAge: feedMaxAge)
        .catchError((Object _) => null);
    return identical(local, _local) ? result : null;
  }

  ({Uri uri, Map<String, String> headers}) playbackAddress(String path) {
    if (!signedIn)
      throw ApiConnectionException('Reconnect to play this video.');
    return (uri: resolve(path), headers: {'Authorization': 'Bearer $_access'});
  }

  Future<Uint8List> communityMedia(String path, {required bool public}) async {
    final local = _local;
    if (local == null || !public) return download(path);
    final key = resolve(path).toString();
    final cached = await local
        .read('feed', key, maxAge: feedMaxAge)
        .catchError((Object _) => null);
    if (!identical(_local, local)) throw ApiException('Your session ended.');
    if (cached != null) return cached;
    final data = await download(path);
    if (!identical(_local, local)) throw ApiException('Your session ended.');
    _feedWrites = _feedWrites.then((_) async {
      if (!identical(_local, local)) return;
      await local.write('feed', key, data);
      await local.trimFeed(bytes: 64 * 1024 * 1024, maxAge: feedMaxAge);
    }).catchError((Object _) {});
    return data;
  }

  Future<void> keepPublicVideoOffline(String path) async {
    await communityMedia(path, public: true);
    await _feedWrites;
    if (await savedCommunityMedia(path) == null) {
      throw ApiException('Could not save this video on your device.');
    }
  }

  Future<Uint8List?> localList(String path, {bool publicOnly = false}) async {
    if (!canOpenOffline || !enableOffline) return null;
    try {
      return await _local?.read(
          publicOnly ? 'feed' : 'history', resolve(path).toString(),
          maxAge: publicOnly ? feedMaxAge : null);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveLocalList(String path, dynamic data,
      {bool publicOnly = false}) async {
    if (!canOpenOffline || !enableOffline) return;
    try {
      await _local?.write(publicOnly ? 'feed' : 'history',
          resolve(path).toString(), utf8.encode(jsonEncode(data)));
    } catch (_) {
      // Full or unavailable phone storage does not interrupt chat sync.
    }
  }

  Future<void> removeLocalList(String path, {bool publicOnly = false}) async {
    if (!canOpenOffline || !enableOffline) return;
    try {
      await _local?.remove(
          publicOnly ? 'feed' : 'history', resolve(path).toString());
    } catch (_) {}
  }

  bool get canSaveEchoDrafts => _local != null && !kIsWeb;

  Future<List<Json>> echoDrafts() async {
    final bytes = await _local?.read('drafts', 'index');
    return bytes == null ? [] : rows(jsonDecode(utf8.decode(bytes)));
  }

  Future<Json> readEchoDraft(String id) async {
    final local = _local;
    final bytes = await local?.read('drafts', id);
    if (bytes == null || !identical(local, _local))
      throw ApiException('Echo draft unavailable.');
    return obj(jsonDecode(utf8.decode(bytes)));
  }

  Future<void> saveEchoDraft(String id, Json draft) async {
    final local = _local;
    if (!canSaveEchoDrafts || local == null)
      throw ApiException('Draft storage is unavailable.');
    final entries = await echoDrafts();
    if (!identical(local, _local)) throw ApiException('Your session ended.');
    if (entries.length >= 10 && !entries.any((item) => item['id'] == id)) {
      throw ApiException('You can keep up to ten Echo drafts on this device.');
    }
    await local.write(
        'drafts', id, utf8.encode(jsonEncode({...draft, 'id': id})));
    await local.write(
        'drafts',
        'index',
        utf8.encode(jsonEncode([
          {
            'id': id,
            'body': draft['body'],
            'updated_at': DateTime.now().toIso8601String()
          },
          ...entries.where((item) => item['id'] != id),
        ])));
  }

  Future<void> deleteEchoDraft(String id) async {
    final local = _local;
    if (local == null) return;
    final entries = await echoDrafts();
    if (!identical(local, _local)) return;
    await local.write(
        'drafts',
        'index',
        utf8.encode(
            jsonEncode(entries.where((entry) => entry['id'] != id).toList())));
    await local.remove('drafts', id);
  }

  Future<Uint8List> downloadChatAttachment(String path,
      {Json? attachment}) async {
    final version = _sessionGeneration;
    final result = await _chatAttachmentBytes(path);
    if (version != _sessionGeneration)
      throw ApiException('Your session ended.');
    final local = _local;
    if (attachment != null && local != null) {
      final operation = _downloadIndexQueue.then((_) async {
        if (!identical(local, _local)) return;
        final key = resolve(path).toString();
        final entries = await _attachmentIndex(local);
        if (entries.any((item) => item['file_url'] == key) ||
            !await local.exists('media', key)) return;
        entries.insert(0, {
          'file_url': key,
          'file_name': attachment['file_name'],
          'content_type': attachment['content_type'],
          'file_size': result.length,
        });
        await local.write('media', 'index', utf8.encode(jsonEncode(entries)));
      });
      _downloadIndexQueue = operation.catchError((Object _) {});
      await _downloadIndexQueue;
    }
    return result;
  }

  Future<List<Json>> _attachmentIndex(LocalFiles local) async {
    try {
      final bytes = await local.read('media', 'index');
      return bytes == null ? [] : rows(jsonDecode(utf8.decode(bytes)));
    } catch (_) {
      return [];
    }
  }

  Future<List<Json>> downloadedAttachments() async {
    final local = _local;
    if (local == null) return [];
    final entries = await _attachmentIndex(local);
    return identical(local, _local) ? entries : [];
  }

  Future<Uint8List> _chatAttachmentBytes(String path) {
    final key = resolve(path).toString();
    final local = _local;
    if (local == null) return download(path);
    return _downloads.putIfAbsent(key, () async {
      try {
        Uint8List? cached;
        try {
          cached = await local.read('media', key);
        } catch (_) {}
        if (cached != null) return cached;
        final downloaded = await download(path);
        try {
          await local.write('media', key, downloaded);
        } catch (_) {}
        return downloaded;
      } finally {
        if (identical(_local, local)) _downloads.remove(key);
      }
    });
  }

  Future<void> clearDownloadedMedia() async {
    final local = _local;
    if (local == null) return;
    final operation = _downloadIndexQueue.then((_) => local.clearMedia());
    _downloadIndexQueue = operation.catchError((Object _) {});
    await operation;
    notifyListeners();
  }

  @override
  void dispose() {
    inboxChanges.close();
    _client.close();
    super.dispose();
  }
}
