import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../api.dart';
import '../ui.dart';
import 'video_source.dart';

class ClipPage extends StatefulWidget {
  const ClipPage({super.key, required this.load, this.edit = false, this.progress, this.embedded = false, this.autoplay = false, this.paused = false});
  final Future<Uint8List> Function() load;
  final bool edit, embedded, autoplay, paused;
  final void Function(int seconds)? progress;

  @override
  State<ClipPage> createState() => _ClipState();
}

class _ClipState extends State<ClipPage> with WidgetsBindingObserver {
  VideoSource? source;
  String? error;
  double start = 0, end = 0, cover = 0;
  Duration played = Duration.zero;
  DateTime? previousTick;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    open();
  }

  Future<void> open() async {
    VideoSource? opened;
    try {
      opened = await VideoSource.fromBytes(await widget.load());
      await opened.controller.initialize();
      final total = opened.controller.value.duration.inMilliseconds / 1000;
      if (total <= 0 || (widget.edit && total > 690)) {
        throw ApiException('Choose a valid video under 11 minutes and 30 seconds.');
      }
      if (!mounted) {
        await opened.dispose();
        return;
      }
      setState(() {
        source = opened;
        end = math.min(total, 90.0);
      });
      opened.controller.addListener(track);
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (widget.autoplay && !widget.paused && (lifecycle == null || lifecycle == AppLifecycleState.resumed)) {
        try {
          await opened.controller.play();
        } catch (_) {
          // Some platforms require tapping Play before audio can start.
        }
      }
    } catch (e) {
      if (opened != null) await opened.dispose();
      if (mounted) setState(() => error = 'Unable to open this video. Try an MP4 clip.');
    }
  }

  void track() {
    final c = source?.controller;
    if (c == null) return;
    final now = DateTime.now();
    final before = previousTick;
    previousTick = c.value.isPlaying && !c.value.isBuffering ? now : null;
    if (before != null) {
      final elapsed = now.difference(before);
      if (elapsed < const Duration(seconds: 1)) played += elapsed;
    }
    if (widget.edit && c.value.isPlaying &&
        c.value.position.inMilliseconds / 1000 >= end) {
      unawaited(c.pause());
    }
  }

  Future<void> seek(double time) =>
      source!.controller.seekTo(Duration(milliseconds: (time * 1000).round()));

  @override
  void didUpdateWidget(covariant ClipPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controller = source?.controller;
    if (widget.paused && !oldWidget.paused && controller != null) {
      unawaited(controller.pause());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      final controller = source?.controller;
      if (controller != null) unawaited(controller.pause());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final current = source;
    if (current != null) {
      current.controller.removeListener(track);
      unawaited(current.dispose());
    }
    widget.progress?.call(played.inSeconds);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = source?.controller;
    final body = controller == null
          ? Center(child: error == null ? const CircularProgressIndicator() : Text(error!))
          : ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: controller,
              builder: (context, value, _) {
                final length = value.duration.inMilliseconds / 1000;
                final position = (value.position.inMilliseconds / 1000).clamp(0.0, length).toDouble();
                final aspect = value.aspectRatio;
                final controls = Row(children: [
                  IconButton(
                    tooltip: value.isPlaying ? 'Pause' : 'Play',
                    icon: Icon(value.isPlaying ? Icons.pause : Icons.play_arrow),
                    onPressed: () async {
                      if (value.isPlaying) {
                        await controller.pause();
                      } else {
                        if (widget.edit && (position < start || position >= end)) await seek(start);
                        if (!widget.edit && position >= length) await seek(0);
                        await controller.play();
                      }
                    },
                  ),
                  Expanded(child: Slider(value: position, max: length, onChanged: seek)),
                  Text('${position.toStringAsFixed(1)} s'),
                ]);
                if (widget.embedded) {
                  return Column(children: [
                    Expanded(child: Center(child: AspectRatio(aspectRatio: aspect, child: VideoPlayer(controller)))),
                    Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: controls),
                  ]);
                }
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    AspectRatio(aspectRatio: aspect, child: VideoPlayer(controller)),
                    controls,
                    if (widget.edit) ...[
                      Text('Clip ${start.toStringAsFixed(1)}–${end.toStringAsFixed(1)} s · cover ${cover.toStringAsFixed(1)} s'),
                      RangeSlider(
                        values: RangeValues(start, end),
                        max: length,
                        onChanged: (range) {
                          if (range.end - range.start < 0.1 || range.end - range.start > 90 || range.start > 600) return;
                          setState(() {
                            start = range.start;
                            end = range.end;
                            cover = cover.clamp(start, math.max(start, end - 0.1)).toDouble();
                          });
                        },
                        onChangeEnd: (range) => seek(range.start),
                      ),
                      OutlinedButton.icon(
                        onPressed: position >= start && position < end
                            ? () => setState(() => cover = position)
                            : null,
                        icon: const Icon(Icons.image_outlined),
                        label: const Text('Use current frame as cover'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(context, <String, dynamic>{
                          'start': start.toStringAsFixed(3),
                          'end': end.toStringAsFixed(3),
                          'cover_time': (cover - start).toStringAsFixed(3)
                        }),
                        child: const Text('Use clip'),
                      ),
                    ]
                  ],
                );
              },
            );
    return widget.embedded ? body : Frame(
      title: widget.edit ? 'Trim and choose a cover' : 'Video',
      child: body,
    );
  }
}
