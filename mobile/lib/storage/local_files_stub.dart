import 'dart:typed_data';

class LocalFiles {
  LocalFiles(String scope);
  Future<Uint8List?> read(String category, String key, {Duration? maxAge}) async => null;
  Future<void> write(String category, String key, Uint8List data) async {}
  Future<void> trimFeed({required int bytes, required Duration maxAge}) async {}
  Future<bool> exists(String category, String key) async => false;
  Future<void> remove(String category, String key) async {}
  Future<void> clearMedia() async {}
  Future<void> purge() async {}
}
