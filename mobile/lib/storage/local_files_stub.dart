import 'dart:typed_data';

class LocalFiles {
  LocalFiles(String scope,
      {Future<Object> Function()? supportDirectory, Uint8List? protectionKey});
  String objectPath(String category, String key) => '';
  Future<Uint8List?> read(String category, String key,
          {Duration? maxAge}) async =>
      null;
  Future<void> write(String category, String key, Uint8List data) async {}
  Future<void> trimFeed({required int bytes, required Duration maxAge}) async {}
  Future<bool> exists(String category, String key) async => false;
  Future<void> remove(String category, String key) async {}
  Future<void> clearMedia() async {}
  Future<void> clearCategory(String category) async {}
  Future<DateTime?> modifiedAt(String category, String key) async => null;
  Future<int> categoryBytes(String category) async => 0;
  void lock() {}
  Future<void> purge() async {}
}
