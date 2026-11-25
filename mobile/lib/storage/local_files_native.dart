import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

String _hash(String value) => sha256.convert(utf8.encode(value)).toString();

/// The operating system protects this directory from other apps.
class LocalFiles {
  LocalFiles(String scope, {Future<Directory> Function()? supportDirectory})
      : _scope = _hash(scope), _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  final String _scope;
  final Future<Directory> Function() _supportDirectory;
  bool _closed = false;
  int _mediaVersion = 0;

  Future<Directory> _root() async {
    final support = await _supportDirectory();
    return Directory('${support.path}/sankofa-local/$_scope');
  }

  Future<File> _file(String category, String key) async =>
      File('${(await _root()).path}/$category/${_hash(key)}');

  Future<Uint8List?> read(String category, String key, {Duration? maxAge}) async {
    if (_closed) return null;
    try {
      final file = await _file(category, key);
      if (maxAge != null && DateTime.now().difference(await file.lastModified()) > maxAge) {
        await file.delete();
        return null;
      }
      final bytes = await file.readAsBytes();
      return _closed ? null : bytes;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> write(String category, String key, Uint8List data) async {
    final version = _mediaVersion;
    bool allowed() => !_closed && (category != 'media' || version == _mediaVersion);
    if (!allowed()) return;
    final file = await _file(category, key);
    if (!allowed()) return;
    final temporary = File('${file.path}.${const Uuid().v4()}.part');
    try {
      await file.parent.create(recursive: true);
      if (!allowed()) return;
      await temporary.writeAsBytes(data, flush: true);
      if (allowed()) await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  Future<void> trimFeed({required int bytes, required Duration maxAge}) async {
    final dir = Directory('${(await _root()).path}/feed');
    if (!await dir.exists()) return;
    final entries = <(File, FileStat)>[];
    await for (final entry in dir.list(followLinks: false)) {
      if (entry is File && !entry.path.endsWith('.part')) entries.add((entry, await entry.stat()));
    }
    entries.sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
    var total = 0;
    for (final (file, stat) in entries) {
      total += stat.size;
      if (total > bytes || DateTime.now().difference(stat.modified) > maxAge) {
        if (await file.exists()) await file.delete();
      }
    }
  }

  Future<bool> exists(String category, String key) async => !_closed && await (await _file(category, key)).exists();

  Future<void> remove(String category, String key) async {
    final file = await _file(category, key);
    if (await file.exists()) await file.delete();
  }

  Future<void> clearMedia() async {
    _mediaVersion++;
    final dir = Directory('${(await _root()).path}/media');
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  Future<void> purge() async {
    _closed = true;
    final dir = await _root();
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}
