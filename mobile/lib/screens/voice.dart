import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:record/record.dart';
import 'package:audioplayers/audioplayers.dart';
import '../ui.dart';

class VoiceRecorderPage extends StatefulWidget {
  const VoiceRecorderPage({super.key});
  @override
  State<VoiceRecorderPage> createState() => _VoiceState();
}

class _VoiceState extends State<VoiceRecorderPage> with WidgetsBindingObserver {
  final recorder = AudioRecorder();
  final player = AudioPlayer();
  final chunks = BytesBuilder(copy: false);
  StreamSubscription<Uint8List>? stream;
  Timer? limit;
  Uint8List? audio;
  bool recording = false, busy = false;
  @override
  void initState() { super.initState(); WidgetsBinding.instance.addObserver(this); }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && recording) unawaited(stop());
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    recording = false; limit?.cancel(); stream?.cancel(); recorder.dispose(); player.dispose(); chunks.clear(); audio = null;
    super.dispose();
  }
  Future<void> start() async {
    if (busy || recording) return;
    setState(() => busy = true);
    try {
      if (!await recorder.hasPermission()) throw Exception('Microphone permission is required to record.');
      if (!mounted) return;
      await player.stop();
      final source = await recorder.startStream(const RecordConfig(encoder: AudioEncoder.pcm16bits, sampleRate: 16000, numChannels: 1));
      if (!mounted) { await recorder.stop(); return; }
      chunks.clear();
      stream = source.listen((bytes) { if (chunks.length + bytes.length <= 1920000) chunks.add(bytes); else if (recording) unawaited(stop()); }, onError: (_) { if (recording) unawaited(stop()); });
      if (mounted) setState(() { recording = true; audio = null; });
      limit = Timer(const Duration(seconds: 60), () => stop());
    } catch (e) { if (mounted) notice(context, e); }
    finally { if (mounted) setState(() => busy = false); }
  }
  Future<void> stop() async {
    if (!mounted || !recording) return;
    setState(() { recording = false; busy = true; });
    limit?.cancel();
    try {
      await recorder.stop(); await stream?.cancel();
      final pcm = chunks.takeBytes();
      if (pcm.isEmpty) throw Exception('No audio was recorded.');
      final bytes = Uint8List(44 + pcm.length);
      final header = ByteData.sublistView(bytes);
      void tag(int offset, String value) => bytes.setRange(offset, offset + value.length, value.codeUnits);
      tag(0, 'RIFF'); header.setUint32(4, 36 + pcm.length, Endian.little); tag(8, 'WAVE'); tag(12, 'fmt ');
      header.setUint32(16, 16, Endian.little); header.setUint16(20, 1, Endian.little); header.setUint16(22, 1, Endian.little);
      header.setUint32(24, 16000, Endian.little); header.setUint32(28, 32000, Endian.little); header.setUint16(32, 2, Endian.little); header.setUint16(34, 16, Endian.little);
      tag(36, 'data'); header.setUint32(40, pcm.length, Endian.little); bytes.setRange(44, bytes.length, pcm);
      if (mounted) setState(() => audio = bytes);
    } catch (e) { if (mounted) notice(context, e); }
    finally { if (mounted) setState(() => busy = false); }
  }
  @override
  Widget build(BuildContext c) => Frame(title: 'Voice message', child: ListView(padding: const EdgeInsets.all(24), children: [
    const Note('Record up to one minute. Listen before sending. Leaving this screen discards the recording.'),
    Icon(recording ? Icons.mic : Icons.mic_none, size: 64, color: recording ? Colors.red : AppColors.secondary),
    FilledButton(onPressed: busy ? null : recording ? stop : start, child: Text(recording ? 'Stop recording' : 'Start recording')),
    if (audio != null) ...[
      TextButton.icon(onPressed: () => attempt(c, () => player.play(BytesSource(audio!, mimeType: 'audio/wav'))), icon: const Icon(Icons.play_arrow), label: const Text('Listen')),
      TextButton(onPressed: () => player.stop(), child: const Text('Stop playback')),
      FilledButton(onPressed: busy ? null : () => Navigator.pop(c, audio), child: const Text('Send voice message')),
    ],
  ]));
}
