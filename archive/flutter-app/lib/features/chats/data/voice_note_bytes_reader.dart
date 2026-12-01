/// Default (unused) implementation - the conditional import in
/// voice_note_recorder.dart always resolves to either
/// voice_note_bytes_reader_io.dart or voice_note_bytes_reader_web.dart at
/// compile time. This file exists only to satisfy the "default" branch
/// dart's conditional-import syntax requires, and is never actually
/// compiled into any real target.
library;

Future<String> buildRecordingPath() async {
  throw UnsupportedError(
    'No platform implementation available for voice note recording.',
  );
}

Future<List<int>> readRecordingBytes(String pathOrUrl) async {
  throw UnsupportedError(
    'No platform implementation available for voice note recording.',
  );
}
