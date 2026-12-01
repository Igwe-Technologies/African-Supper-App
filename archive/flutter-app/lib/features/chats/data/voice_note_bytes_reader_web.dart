import 'package:http/http.dart' as http;

/// Web implementation: `record`'s `path` argument to `start()` is ignored
/// on web (see record_web's RecordPluginWebWrapper) - it always returns a
/// `blob:` URL from `stop()` instead of writing to a real path. A dummy
/// path is still returned here to satisfy the shared call site's
/// `path:` parameter, but it is never used by the web platform channel.
Future<String> buildRecordingPath() async {
  return 'voice-note-${DateTime.now().millisecondsSinceEpoch}.m4a';
}

/// `pathOrUrl` here is actually the `blob:` object URL record_web's
/// `stop()` returns - fetch it via a plain HTTP GET (works for blob:
/// URLs in the browser) to get the raw recorded bytes.
Future<List<int>> readRecordingBytes(String pathOrUrl) async {
  final response = await http.get(Uri.parse(pathOrUrl));
  return response.bodyBytes;
}
