import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/session_store.dart';
import 'package:sankofa_connect/storage/local_files.dart';
import 'package:sankofa_connect/storage/offline_media.dart';

const base = 'https://echo.test/api/v1/';
const oldScope = 'sankofa.session.v1.$base';
const direct =
    '/api/v1/messaging/attachments/8819512e-b852-4b18-ad5a-234567800011/';
const group =
    '/api/v1/groups/8819512e-b852-4b18-ad5a-234567800012/messages/8819512e-b852-4b18-ad5a-234567800013/voice/';
const picture = [137, 80, 78, 71, 24, 97, 81, 6, 8];
const recording = [82, 73, 70, 70, 9, 14, 17];

http.Response tokens(String id) => http.Response(
    jsonEncode({
      'access': 'access',
      'refresh': 'refresh',
      'user': {'id': id, 'capabilities': <String, dynamic>{}}
    }),
    200);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('legacy files migrate across client restarts and stay account locked',
      () async {
    final root = await Directory.systemTemp.createTemp('echo-upgrade-');
    addTearDown(() => root.delete(recursive: true));
    final store = MemorySessionStore();
    await store.write(
        oldScope, jsonEncode({'refresh': 'refresh', 'device_id': 'device'}));
    await store.write('$oldScope.offline',
        jsonEncode({'id': 'first', 'key': 'old', 'device_id': 'device'}));
    LocalFiles files(String scope, Uint8List? key) => LocalFiles(scope,
        supportDirectory: () async => root, protectionKey: key);
    final legacy = files('$oldScope.old', null);
    final original = {
      direct: (name: 'Picture', mime: 'image/png', data: picture),
      group: (name: 'Voice note', mime: 'audio/wav', data: recording),
    };
    for (final entry in original.entries) {
      await legacy.write('media', 'https://echo.test${entry.key}',
          Uint8List.fromList(entry.value.data));
    }
    await legacy.write('feed', 'thumbnail', Uint8List.fromList(picture));
    await legacy.write(
        'media',
        'index',
        utf8.encode(jsonEncode([
          for (final entry in original.entries)
            {
              'file_url': 'https://echo.test${entry.key}',
              'file_name': entry.value.name,
              'content_type': entry.value.mime,
              'file_size': entry.value.data.length
            },
        ])));
    var available = false;
    var revoked = false;
    var getRequests = 0;
    String user = 'first';
    SankofaApi reopen() => SankofaApi(
        baseUrl: base,
        enableOffline: true,
        sessionStore: store,
        localFiles: files,
        client: MockClient((request) async {
          if (request.url.path.contains('/auth/')) {
            return available ? tokens(user) : http.Response('{}', 503);
          }
          if (request.method == 'HEAD')
            return http.Response('', revoked ? 404 : 200);
          getRequests++;
          throw http.ClientException('No network');
        }));

    final updated = reopen();
    await expectLater(updated.restoreSession(), throwsA(isA<ApiException>()));
    expect(updated.canOpenOffline, isTrue);
    final items = await updated.downloadedAttachments();
    expect(items, hasLength(2));
    for (final item in items) {
      expect(item['version'], 2);
      expect(item['relative_path'], startsWith('downloads/'));
      expect(await updated.openDownloadedMedia(item),
          original[item['file_url']]!.data);
    }
    await updated.saveEchoDraft('video-draft', {
      'body': 'Unfinished',
      'status': 'waiting',
      'attachments': [
        {'asset': 'video', 'video': true, 'trim': <String, dynamic>{}},
      ],
    }, data: {
      'video': Uint8List.fromList(recording)
    });
    await updated.clearMediaCache();
    expect(await legacy.read('feed', 'thumbnail'), isNull);
    updated.dispose();

    final restarted = reopen();
    await expectLater(restarted.restoreSession(), throwsA(isA<ApiException>()));
    expect(await restarted.openDownloadedMedia(items.last),
        original[items.last['file_url']]!.data);
    final draft = await restarted.readEchoDraft('video-draft');
    expect(draft['status'], 'waiting');
    expect(rows(draft['attachments']).single['bytes'], recording);
    expect(getRequests, 0);

    available = true;
    await restarted.restoreSession();
    revoked = true;
    await expectLater(
        restarted.openDownloadedMedia(items.last),
        throwsA(isA<ApiException>()
            .having((error) => error.status, 'status', 404)));
    expect(
        (await restarted.downloadedAttachments())
            .singleWhere((item) => item['id'] == items.last['id'])['status'],
        'revoked');
    await restarted.clear(preserveOffline: true);
    expect(await restarted.downloadedAttachments(), isEmpty);

    user = 'second';
    await restarted
        .authenticate('auth/email/login/', {'email': 'second@example.test'});
    expect(await restarted.downloadedAttachments(), isEmpty);
    user = 'first';
    await restarted
        .authenticate('auth/email/login/', {'email': 'first@example.test'});
    expect(
        (await restarted.downloadedAttachments())
            .where((item) => item['status'] == 'available'),
        hasLength(1));
    await restarted.logout();
    expect(await restarted.downloadedAttachments(), isEmpty);
    expect(store.values.keys.any((key) => key.contains('.first.key')), isFalse);
    restarted.dispose();
  });

  test('partial authorized downloads resume without retrieving earlier bytes',
      () async {
    final root = await Directory.systemTemp.createTemp('echo-resume-');
    addTearDown(() => root.delete(recursive: true));
    final sessions = MemorySessionStore();
    final length = OfflineMedia.partSize + 8;
    final expected =
        Uint8List.fromList(List.generate(length, (index) => index % 127));
    final requests = <String>[];
    var dropSecondPart = true;
    SankofaApi client() => SankofaApi(
        baseUrl: base,
        enableOffline: true,
        sessionStore: sessions,
        localFiles: (scope, key) => LocalFiles(scope,
            supportDirectory: () async => root, protectionKey: key),
        client: MockClient((r) async {
          if (r.url.path.contains('/auth/')) return tokens('first');
          if (r.method == 'HEAD')
            return http.Response('', 200, headers: {
              'content-length': '$length',
              'accept-ranges': 'bytes',
              'etag': '"fixture"',
            });
          final range = r.headers['Range']!;
          requests.add(range);
          expect(r.headers['If-Range'], '"fixture"');
          final bounds = range.substring(6).split('-').map(int.parse).toList();
          if (dropSecondPart && bounds.first > 0)
            throw http.ClientException('Interrupted');
          return http.Response.bytes(
              expected.sublist(bounds.first, bounds.last + 1), 206,
              headers: {
                'content-range': 'bytes ${bounds.first}-${bounds.last}/$length',
                'etag': '"fixture"',
              });
        }));
    final first = client();
    await first.authenticate('auth/email/login/', {});
    final attachment = {
      'file_name': 'Video',
      'content_type': 'video/mp4',
      'file_size': length
    };
    await expectLater(
        first.downloadChatAttachment(direct, attachment: attachment),
        throwsA(isA<ApiConnectionException>()));
    expect((await first.downloadedAttachments()).single['status'], 'waiting');
    first.dispose();

    final restored = client();
    dropSecondPart = false;
    requests.clear();
    await restored.restoreSession();
    final resumed =
        await restored.downloadChatAttachment(direct, attachment: attachment);
    expect(requests, ['bytes=${OfflineMedia.partSize}-${length - 1}']);
    expect(resumed, expected);
    expect(
        (await restored.downloadedAttachments()).single['sha256'], isNotEmpty);
    expect((await restored.offlineStorageSizes()).incomplete, 0);
    restored.dispose();
  });

  test('manual media fetch still reaches Echo when file metadata is delayed',
      () async {
    final root = await Directory.systemTemp.createTemp('echo-manual-download-');
    addTearDown(() => root.delete(recursive: true));
    final methods = <String>[];
    final api = SankofaApi(
        baseUrl: base,
        enableOffline: true,
        localFiles: (scope, key) => LocalFiles(scope,
            supportDirectory: () async => root, protectionKey: key),
        client: MockClient((request) async {
          if (request.url.path.contains('/auth/')) return tokens('first');
          expect(request.headers['Authorization'], 'Bearer access');
          methods.add(request.method);
          return request.method == 'HEAD'
              ? http.Response('', 503)
              : http.Response.bytes(picture, 200);
        }));
    addTearDown(api.dispose);
    await api.authenticate('auth/email/login/', {});
    expect(
        await api.downloadChatAttachment(direct, attachment: {
          'file_name': 'Picture',
          'content_type': 'image/png',
          'file_size': picture.length,
        }),
        picture);
    expect(methods, ['HEAD', 'GET']);
    expect((await api.downloadedAttachments()).single['status'], 'available');
  });

  test('encrypted files can be read only with the account key and intact bytes',
      () async {
    final root = await Directory.systemTemp.createTemp('echo-encrypted-');
    addTearDown(() => root.delete(recursive: true));
    final same = Uint8List.fromList(List.filled(32, 7));
    final different = Uint8List.fromList(List.filled(32, 8));
    LocalFiles open(Uint8List key) => LocalFiles('account',
        supportDirectory: () async => root, protectionKey: key);
    final phrase = utf8.encode('Sensitive voice content retained locally.');
    await open(same).write('downloads', 'recording', phrase);
    final file = await root
        .list(recursive: true)
        .where((file) => file is File)
        .first as File;
    expect(await file.readAsBytes(), isNot(containsAllInOrder(phrase)));
    expect(await open(different).read('downloads', 'recording'), isNull);
    expect(await open(same).read('downloads', 'recording'), phrase);
    await file.writeAsBytes([0], mode: FileMode.append);
    expect(await open(same).read('downloads', 'recording'), isNull);
  });
}
