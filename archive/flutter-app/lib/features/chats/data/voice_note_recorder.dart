import 'dart:async';

import 'package:record/record.dart';

import 'voice_note_bytes_reader.dart'
    if (dart.library.io) 'voice_note_bytes_reader_io.dart'
    if (dart.library.html) 'voice_note_bytes_reader_web.dart';

/// Result of a completed voice-note recording: the raw audio bytes ready
/// to hand to [ChatRepository.sendAttachment]/[ChatThreadController.
/// sendAttachment], plus how long the recording ran.
class VoiceNoteRecording {
  const VoiceNoteRecording({
    required this.bytes,
    required this.durationSeconds,
    required this.filename,
  });

  final List<int> bytes;
  final int durationSeconds;
  final String filename;
}

/// Thin wrapper around [AudioRecorder] (package:record) that handles the
/// platform differences the raw package leaves to callers:
/// - On IO platforms (Android/iOS/desktop) `start()` needs a real file
///   path (from `getTemporaryDirectory()`), and bytes are read back from
///   that file after `stop()`.
/// - On Web, `path` is ignored and `stop()` instead returns a blob: URL,
///   which needs to be fetched to get raw bytes.
///
/// Both cases are unified behind [startRecording]/[stopRecording] so the
/// composer UI never needs to know which platform it's running on.
class VoiceNoteRecorder {
  VoiceNoteRecorder() : _recorder = AudioRecorder();

  final AudioRecorder _recorder;
  DateTime? _startedAt;
  String? _pendingPath;

  /// Checks (and if needed requests) microphone permission, then starts
  /// recording. Returns false if permission was denied.
  Future<bool> startRecording() async {
    final hasPermission = await _recorder.hasPermission();
    if (!hasPermission) return false;

    _pendingPath = await buildRecordingPath();
    _startedAt = DateTime.now();
    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000),
      path: _pendingPath!,
    );
    return true;
  }

  Future<bool> get isRecording => _recorder.isRecording();

  /// Stops the active recording and returns the captured audio as bytes
  /// ready for upload, or `null` if nothing was recorded (e.g. stopped
  /// almost immediately with no audio captured).
  Future<VoiceNoteRecording?> stopRecording() async {
    final outputPath = await _recorder.stop();
    final startedAt = _startedAt;
    _startedAt = null;
    if (outputPath == null || startedAt == null) return null;

    final durationSeconds = DateTime.now().difference(startedAt).inSeconds;
    final bytes = await readRecordingBytes(outputPath);
    if (bytes.isEmpty) return null;

    return VoiceNoteRecording(
      bytes: bytes,
      durationSeconds: durationSeconds,
      filename: 'voice-note-${DateTime.now().millisecondsSinceEpoch}.m4a',
    );
  }

  /// Cancels an in-progress recording without producing an attachment
  /// (e.g. user slides to cancel).
  Future<void> cancelRecording() async {
    _startedAt = null;
    await _recorder.cancel();
  }

  void dispose() {
    _recorder.dispose();
  }
}
