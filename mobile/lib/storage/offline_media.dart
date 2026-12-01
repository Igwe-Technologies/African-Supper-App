import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'local_files.dart';

typedef MediaRecord = Map<String, dynamic>;

/// All records in a store belong to one authenticated account and API origin.
class OfflineMedia {
  OfflineMedia(this.files, this.legacy, this.account, this.resolve);
  final LocalFiles files;
  final LocalFiles legacy;
  final String account;
  final Uri Function(String) resolve;

  static const version = 2;
  static const maxBytes = 48 * 1024 * 1024;
  static const accessLifetime = Duration(days: 30);
  Future<void> _tail = Future.value();
  bool _migrated = false;

  Future<T> _serial<T>(Future<T> Function() work) {
    final next = _tail.then((_) => work());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  /// The API verifies the server origin. Only actual media routes are indexed.
  MediaRecord? describe(String address, MediaRecord source) {
    final uri = resolve(address);
    if (uri.queryParameters.containsKey('thumbnail')) return null;
    final path =
        uri.pathSegments.where((segment) => segment.isNotEmpty).toList();
    final count = path.length;
    String? key;
    String? parent;
    if (count >= 3 &&
        path[count - 3] == 'messaging' &&
        path[count - 2] == 'attachments') {
      key = 'chat:${path.last}';
    } else if (count >= 5 &&
        path[count - 5] == 'groups' &&
        path[count - 3] == 'messages' &&
        path.last == 'voice') {
      key = 'group:${path[count - 2]}';
      parent = path[count - 4];
    } else if (count >= 4 &&
        path[count - 4] == 'social' &&
        path[count - 3] == 'media' &&
        path.last == 'download') {
      key = 'echo:${path[count - 2]}';
    } else if (count >= 4 &&
        path[count - 4] == 'social' &&
        path[count - 3] == 'posts' &&
        path.last == 'card' &&
        source['card_page'] is String) {
      key = 'card:${path[count - 2]}:${source['card_page']}';
      parent = path[count - 2];
    }
    if (key == null) return null;
    return {
      'id': key,
      'account': account,
      'conversation_id': source['conversation_id'] ?? parent,
      'conversation_title': source['conversation_title'],
      'echo_id': source['echo_id'] ?? (key.startsWith('card:') ? parent : null),
      'file_url': uri.replace(query: '', fragment: '').path,
      'file_name': source['file_name'] ?? 'Attachment',
      'content_type': source['content_type'] ?? 'application/octet-stream',
      'original_size': source['original_size'] ?? source['file_size'],
      'duration_seconds': source['duration_seconds'],
      'card_page': source['card_page'],
      'media_kind': source['media_kind'],
      if (source['auto_limit'] != null) 'auto_limit': source['auto_limit'],
      if (source['network'] != null) 'network': source['network'],
      'relative_path': files.objectPath('downloads', key),
      'access': 'account',
      'version': version,
    };
  }

  List<MediaRecord> _decode(Uint8List? bytes) {
    if (bytes == null) return [];
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! List) return [];
    return data
        .whereType<Map>()
        .map((r) => Map<String, dynamic>.from(r))
        .toList();
  }

  Future<List<MediaRecord>> _index() async {
    final data = await files.read('download-index', 'items');
    if (data == null && await files.exists('download-index', 'items')) {
      throw StateError('The saved download index could not be read.');
    }
    return _decode(data);
  }

  Future<List<MediaRecord>> _legacyIndex() async {
    try {
      return _decode(await legacy.read('media', 'index'));
    } on FormatException {
      // Leave the original files in place. A known attachment can recover one.
      return [];
    }
  }

  Future<void> _saveIndex(List<MediaRecord> index) =>
      files.write('download-index', 'items', utf8.encode(jsonEncode(index)));

  String digest(Uint8List bytes) => sha256.convert(bytes).toString();

  bool _valid(Uint8List bytes, MediaRecord item) =>
      bytes.isNotEmpty &&
      bytes.length == item['file_size'] &&
      digest(bytes) == item['sha256'];

  Future<void> migrate() => _serial(() async {
        if (_migrated || await files.exists('download-index', 'migration-2')) {
          _migrated = true;
          return;
        }
        final records = await _index();
        final byId = {for (final item in records) item['id']: item};
        for (final old in await _legacyIndex()) {
          final address = old['file_url'];
          if (address is! String) continue;
          MediaRecord? record;
          try {
            record = describe(address, old);
          } catch (_) {
            continue; // Never import a different server's files.
          }
          if (record == null || byId.containsKey(record['id'])) continue;
          final saved = await legacy.read('media', address);
          if (saved == null ||
              saved.length != old['file_size'] ||
              saved.isEmpty ||
              saved.length > maxBytes) continue;
          final id = record['id'] as String;
          final date =
              (await legacy.modifiedAt('media', address))?.toIso8601String();
          final migrated = {
            ...record,
            'file_size': saved.length,
            'sha256': digest(saved),
            'downloaded_at': date,
            'authorized_at': date,
            'status': 'available',
            'legacy_key': address,
          };
          await files.write('downloads', id, saved);
          final readBack = await files.read('downloads', id);
          if (readBack == null || !_valid(readBack, migrated)) {
            throw StateError('Could not verify the media migration.');
          }
          byId[id] = migrated;
        }
        await _saveIndex(byId.values.toList());
        await files.write(
            'download-index', 'migration-2', Uint8List.fromList([2]));
        _migrated = true;
        for (final item in byId.values) {
          final address = item['legacy_key'];
          if (address is! String) continue;
          try {
            if (await read(item) != null) await legacy.remove('media', address);
          } catch (_) {
            // Keep the old copy if a verified cleanup could not finish.
          }
        }
      });

  Future<List<MediaRecord>> items() async {
    await migrate();
    return _serial(() async => (await _index()).reversed.toList());
  }

  Future<MediaRecord?> entry(String id) async {
    await migrate();
    return _serial(() async {
      for (final item in await _index()) {
        if (item['id'] == id) return item;
      }
      return null;
    });
  }

  bool validLease(MediaRecord item) {
    final stamp = DateTime.tryParse('${item['authorized_at']}');
    final now = DateTime.now().toUtc();
    return stamp != null &&
        !stamp.isAfter(now) &&
        now.difference(stamp) <= accessLifetime &&
        item['status'] == 'available';
  }

  Future<Uint8List?> read(MediaRecord item) async {
    if (item['account'] != account || item['status'] != 'available')
      return null;
    final bytes = await files.read('downloads', item['id'] as String);
    return bytes != null && _valid(bytes, item) ? bytes : null;
  }

  Future<void> accessed(String id,
          {required bool online, bool opened = true}) =>
      _serial(() async {
        final list = await _index();
        for (final item in list) {
          if (item['id'] != id || item['status'] != 'available') continue;
          final now = DateTime.now().toUtc();
          final previous = DateTime.tryParse('${item['last_access_at']}');
          if (!online &&
              previous != null &&
              now.difference(previous).inHours < 1) return;
          if (opened) item['last_access_at'] = now.toIso8601String();
          if (online) item['authorized_at'] = now.toIso8601String();
          await _saveIndex(list);
          break;
        }
      });

  Future<void> mark(MediaRecord record, String status) => _serial(() async {
        final id = record['id'];
        final list = await _index();
        if (list
            .any((item) => item['id'] == id && item['status'] == 'available'))
          return;
        await _saveIndex([
          ...list.where((item) => item['id'] != id),
          {...record, 'status': status},
        ]);
      });

  Future<void> put(MediaRecord record, Uint8List bytes,
          {DateTime? authorizedAt}) =>
      _serial(() async {
        if (bytes.isEmpty || bytes.length > maxBytes) {
          throw StateError('The offline file exceeds the supported size.');
        }
        final id = record['id'] as String;
        final list = await _index();
        final now = DateTime.now().toUtc().toIso8601String();
        await files.write('downloads', id, bytes);
        final saved = {
          ...record,
          'file_size': bytes.length,
          'sha256': digest(bytes),
          'downloaded_at': authorizedAt?.toIso8601String() ?? now,
          'last_access_at': now,
          'authorized_at': authorizedAt?.toIso8601String() ?? now,
          'status': 'available',
        };
        await _saveIndex([...list.where((item) => item['id'] != id), saved]);
      });

  Future<void> remove(String id, {bool revoked = false}) => _serial(() async {
        final records = await _index();
        for (final item in records) {
          if (item['id'] == id && item['legacy_key'] is String) {
            await legacy.remove('media', item['legacy_key'] as String);
          }
        }
        await _saveIndex([
          for (final item in records)
            if (item['id'] != id)
              item
            else if (revoked)
              {...item, 'status': 'revoked'},
        ]);
        await files.remove('downloads', id);
        await clearPartial(id);
      });

  Future<Map<String, dynamic>?> partial(String id) async {
    final raw = await files.read('download-parts', '$id-meta');
    if (raw == null) return null;
    return Map<String, dynamic>.from(jsonDecode(utf8.decode(raw)) as Map);
  }

  Future<void> savePart(String id, int offset, Uint8List data,
      {required int total, required String etag}) async {
    await files.write('download-parts', '$id-$offset', data);
    await files.write(
        'download-parts',
        '$id-meta',
        utf8.encode(jsonEncode({
          'total': total,
          'etag': etag,
          'next': offset + data.length,
        })));
  }

  Future<Uint8List?> readPart(String id, int offset) =>
      files.read('download-parts', '$id-$offset');

  Future<void> clearPartial(String id) async {
    final info = await partial(id);
    final next = info?['next'];
    if (next is! int || next < 0 || next > maxBytes) {
      await files.remove('download-parts', '$id-0');
      await files.remove('download-parts', '$id-meta');
      return;
    }
    for (var offset = 0;
        offset <= next && offset < maxBytes;
        offset += partSize) {
      await files.remove('download-parts', '$id-$offset');
    }
    await files.remove('download-parts', '$id-meta');
  }

  static const partSize = 1024 * 1024;

  Future<int> permanentBytes() => files.categoryBytes('downloads');
  Future<int> partialBytes() => files.categoryBytes('download-parts');
  Future<int> temporaryBytes() => legacy.categoryBytes('feed');
  Future<void> clearTemporary() => legacy.clearCategory('feed');

  Future<void> clearDownloads() => _serial(() async {
        await _saveIndex([]);
        await files.clearCategory('downloads');
        await files.clearCategory('download-parts');
        await legacy.clearMedia();
      });
}

class DownloadControl {
  bool paused = false;
  void pause() => paused = true;
}

class DownloadPaused implements Exception {
  const DownloadPaused();
  @override
  String toString() => 'Download paused. Tap to resume.';
}
