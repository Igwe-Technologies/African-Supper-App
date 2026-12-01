import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// IO (Android/iOS/desktop) implementation: `record` needs a real file
/// path to write to, and we read the bytes back from that file once
/// recording stops.
Future<String> buildRecordingPath() async {
  final dir = await getTemporaryDirectory();
  final filename = 'voice-note-${DateTime.now().millisecondsSinceEpoch}.m4a';
  return '${dir.path}/$filename';
}

Future<List<int>> readRecordingBytes(String pathOrUrl) async {
  final file = File(pathOrUrl);
  if (!await file.exists()) return const [];
  return file.readAsBytes();
}
