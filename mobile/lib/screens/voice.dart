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
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && recording) unawaited(stop());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    recording = false;
    limit?.cancel();
    stream?.cancel();
    recorder.dispose();
    player.dispose();
    chunks.clear();
    audio = null;
    super.dispose();
  }

  Future<void> start() async {
    if (busy || recording) return;
    setState(() => busy = true);
    try {
      if (!await recorder.hasPermission())
        throw Exception('Microphone permission is required to record.');
      if (!mounted) return;
      await player.stop();
      final source = await recorder.startStream(const RecordConfig(
          encoder: AudioEncoder.pcm16bits, sampleRate: 16000, numChannels: 1));
      if (!mounted) {
        await recorder.stop();
        return;
      }
      chunks.clear();
      stream = source.listen((bytes) {
        if (chunks.length + bytes.length <= 1920000)
          chunks.add(bytes);
        else if (recording) unawaited(stop());
      }, onError: (_) {
        if (recording) unawaited(stop());
      });
      if (mounted)
        setState(() {
          recording = true;
          audio = null;
        });
      limit = Timer(const Duration(seconds: 60), () => stop());
    } catch (e) {
      if (mounted) notice(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> stop() async {
    if (!mounted || !recording) return;
    setState(() {
      recording = false;
      busy = true;
    });
    limit?.cancel();
    try {
      await recorder.stop();
      await stream?.cancel();
      final pcm = chunks.takeBytes();
      if (pcm.isEmpty) throw Exception('No audio was recorded.');
      // Downsample the known 16 kHz mono stream for a smaller voice upload.
      final samples = ByteData.sublistView(pcm);
      final frames = pcm.length ~/ 4;
      if (frames == 0) throw Exception('No audio was recorded.');
      final bytes = Uint8List(44 + frames * 2);
      final header = ByteData.sublistView(bytes);
      void tag(int offset, String value) =>
          bytes.setRange(offset, offset + value.length, value.codeUnits);
      tag(0, 'RIFF');
      header.setUint32(4, bytes.length - 8, Endian.little);
      tag(8, 'WAVE');
      tag(12, 'fmt ');
      header.setUint32(16, 16, Endian.little);
      header.setUint16(20, 1, Endian.little);
      header.setUint16(22, 1, Endian.little);
      header.setUint32(24, 8000, Endian.little);
      header.setUint32(28, 16000, Endian.little);
      header.setUint16(32, 2, Endian.little);
      header.setUint16(34, 16, Endian.little);
      tag(36, 'data');
      header.setUint32(40, bytes.length - 44, Endian.little);
      for (var i = 0; i < frames; i++) {
        final offset = i * 4;
        final first = samples.getInt16(offset, Endian.little);
        final second = samples.getInt16(offset + 2, Endian.little);
        header.setInt16(44 + 2 * i, (first + second) ~/ 2, Endian.little);
      }
      if (mounted) setState(() => audio = bytes);
    } catch (e) {
      if (mounted) notice(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Voice message',
      child: ListView(padding: const EdgeInsets.all(24), children: [
        const Note(
            'Record up to one minute. Listen before sending. Leaving this screen discards the recording.'),
        Icon(recording ? Icons.mic : Icons.mic_none,
            size: 64,
            color: recording
                ? Theme.of(c).colorScheme.error
                : Theme.of(c).colorScheme.secondary),
        FilledButton(
            onPressed: busy
                ? null
                : recording
                    ? stop
                    : start,
            child: Text(recording ? 'Stop recording' : 'Start recording')),
        if (audio != null) ...[
          TextButton.icon(
              onPressed: () => attempt(
                  c,
                  () =>
                      player.play(BytesSource(audio!, mimeType: 'audio/wav'))),
              icon: const Icon(Icons.play_arrow),
              label: const Text('Listen')),
          TextButton(
              onPressed: () => player.stop(),
              child: const Text('Stop playback')),
          FilledButton(
              onPressed: busy ? null : () => Navigator.pop(c, audio),
              child: const Text('Send voice message')),
        ],
      ]));
}

/// Plays already-authorized message audio. WAV peaks are computed locally
/// after the user downloads the clip.
class VoicePlayback extends StatefulWidget {
  const VoicePlayback(
      {super.key, required this.load, required this.mime, this.seconds});
  final Future<Uint8List> Function() load;
  final String mime;
  final int? seconds;

  @override
  State<VoicePlayback> createState() => _VoicePlaybackState();
}

class _VoicePlaybackState extends State<VoicePlayback>
    with WidgetsBindingObserver {
  final player = AudioPlayer();
  final subscriptions = <StreamSubscription<dynamic>>[];
  PlayerState state = PlayerState.stopped;
  Duration position = Duration.zero, duration = Duration.zero;
  Uint8List? bytes;
  List<double> peaks = const [];
  bool opening = false, failedToOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    duration = Duration(seconds: widget.seconds ?? 0);
    subscriptions.addAll([
      player.onPlayerStateChanged.listen((value) {
        if (mounted) setState(() => state = value);
      }),
      player.onDurationChanged.listen((value) {
        if (mounted) setState(() => duration = value);
      }),
      player.onPositionChanged.listen((value) {
        if (mounted) setState(() => position = value);
      }),
    ]);
  }

  Future<void> play() async {
    if (opening) return;
    setState(() {
      opening = true;
      failedToOpen = false;
    });
    try {
      if (state == PlayerState.playing) {
        await player.pause();
      } else if (state == PlayerState.paused) {
        await player.resume();
      } else {
        final audio = bytes ?? await widget.load();
        if (!mounted) return;
        if (bytes == null) {
          bytes = audio;
          peaks = widget.mime == 'audio/wav' ? _wavePeaks(audio) : const [];
        }
        await player.play(BytesSource(audio, mimeType: widget.mime));
      }
    } catch (e) {
      if (mounted) {
        setState(() => failedToOpen = true);
        notice(context, e);
      }
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState value) {
    if (value != AppLifecycleState.resumed && state == PlayerState.playing) {
      unawaited(player.pause());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final sub in subscriptions) {
      unawaited(sub.cancel());
    }
    unawaited(player.dispose());
    super.dispose();
  }

  String clock(Duration value) =>
      '${value.inMinutes}:${(value.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = duration > Duration.zero
        ? (position.inMilliseconds / duration.inMilliseconds)
            .clamp(0.0, 1.0)
            .toDouble()
        : 0.0;
    return Card(
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(EchoSpace.sm),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (opening)
            const LinearProgressIndicator(
                semanticsLabel: 'Opening voice message'),
          Row(children: [
            IconButton.filledTonal(
              tooltip: failedToOpen
                  ? 'Retry voice message'
                  : state == PlayerState.playing
                      ? 'Pause audio'
                      : 'Play voice message',
              onPressed: opening ? null : play,
              icon: Icon(state == PlayerState.playing
                  ? Icons.pause
                  : Icons.play_arrow),
            ),
            const SizedBox(width: EchoSpace.md),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  const Text('Voice message'),
                  Text('${clock(position)} / ${clock(duration)}',
                      style: theme.textTheme.bodySmall),
                ])),
            if (bytes != null)
              IconButton(
                  tooltip: 'Stop playback',
                  onPressed: () async {
                    await player.stop();
                    if (mounted) setState(() => position = Duration.zero);
                  },
                  icon: const Icon(Icons.stop)),
          ]),
          if (peaks.isNotEmpty)
            ExcludeSemantics(
                child: SizedBox(
                    height: 28,
                    width: double.infinity,
                    child: CustomPaint(
                        painter: _WavePainter(
                            peaks,
                            progress,
                            theme.colorScheme.secondary,
                            theme.colorScheme.outline)))),
          if (bytes != null && duration > Duration.zero)
            Slider(
              value: progress,
              semanticFormatterCallback: (value) => clock(Duration(
                  milliseconds: (duration.inMilliseconds * value).round())),
              onChanged: (value) => player.seek(Duration(
                  milliseconds: (duration.inMilliseconds * value).round())),
            ),
        ]),
      ),
    );
  }
}

List<double> _wavePeaks(Uint8List bytes) {
  if (bytes.length < 44) return const [];
  final data = ByteData.sublistView(bytes);
  bool tag(int at, String name) =>
      name.codeUnits.indexed.every((entry) => bytes[at + entry.$1] == entry.$2);
  if (!tag(0, 'RIFF') || !tag(8, 'WAVE')) return const [];
  var pcm16 = false;
  for (var at = 12; at + 8 <= bytes.length;) {
    final length = data.getUint32(at + 4, Endian.little);
    final start = at + 8;
    final end = start + length;
    if (end > bytes.length) return const [];
    if (tag(at, 'fmt ') && length >= 16) {
      pcm16 = data.getUint16(start, Endian.little) == 1 &&
          data.getUint16(start + 14, Endian.little) == 16;
    }
    if (pcm16 && tag(at, 'data') && length >= 72) {
      final samples = length ~/ 2;
      return List.generate(36, (index) {
        final from = index * samples ~/ 36;
        final to = (index + 1) * samples ~/ 36;
        final stride = (to - from).clamp(1, 64).toInt();
        final step = ((to - from) ~/ stride).clamp(1, samples).toInt();
        var peak = 0;
        for (var sample = from; sample < to; sample += step) {
          final n = data.getInt16(start + sample * 2, Endian.little).abs();
          if (n > peak) peak = n;
        }
        return peak / 32768;
      });
    }
    at = end + length % 2;
  }
  return const [];
}

class _WavePainter extends CustomPainter {
  const _WavePainter(this.peaks, this.progress, this.played, this.rest);
  final List<double> peaks;
  final double progress;
  final Color played, rest;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width / peaks.length;
    final stroke = Paint()
      ..strokeWidth = (width * .48).clamp(1.0, 3.5).toDouble()
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < peaks.length; i++) {
      final x = width * (i + .5);
      final amplitude = size.height * (.08 + .39 * peaks[i]);
      stroke.color = i / peaks.length < progress ? played : rest;
      canvas.drawLine(Offset(x, size.height / 2 - amplitude),
          Offset(x, size.height / 2 + amplitude), stroke);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.peaks != peaks ||
      old.progress != progress ||
      old.played != played ||
      old.rest != rest;
}
