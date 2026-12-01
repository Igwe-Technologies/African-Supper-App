import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import '../api.dart';
import '../ui.dart';
import 'video_source.dart';

const clipLooks = {
  'original': 'Original',
  'mono': 'Black & white',
  'vivid': 'Vivid',
  'soft': 'Soft'
};
const clipStickers = {
  'none': 'None',
  'heart': '♥ Heart',
  'star': '★ Star',
  'sparkle': '✦ Sparkle'
};

class ClipPage extends StatefulWidget {
  const ClipPage(
      {super.key,
      required this.load,
      this.edit = false,
      this.progress,
      this.embedded = false,
      this.autoplay = false,
      this.paused = false,
      this.initial = const {},
      this.placeholder,
      this.streamSource,
      this.loadOnDemand = false});
  final Future<Uint8List> Function() load;
  final bool edit, embedded, autoplay, paused, loadOnDemand;
  final Json initial;
  final Widget? placeholder;
  final Future<VideoSource?> Function()? streamSource;
  final void Function(int seconds)? progress;

  @override
  State<ClipPage> createState() => _ClipState();
}

class _ClipState extends State<ClipPage> with WidgetsBindingObserver {
  VideoSource? source;
  String? error;
  double start = 0, end = 0, cover = 0;
  bool muted = false;
  late bool waitingForPlay = widget.loadOnDemand;
  bool requestedPlay = false;
  double speed = 1;
  late String look = widget.initial['video_filter'] as String? ?? 'original';
  late String sticker = widget.initial['sticker'] as String? ?? 'none';
  late final caption =
      TextEditingController(text: widget.initial['video_caption'] as String?);
  late Uint8List? coverBytes = widget.initial['cover_bytes'] as Uint8List?;
  bool choosingCover = false;

  Future<void> chooseCover() async {
    setState(() => choosingCover = true);
    try {
      final file = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          maxWidth: 1280,
          maxHeight: 1280,
          imageQuality: 85);
      if (file == null || !mounted) return;
      if (await file.length() > 4 * 1024 * 1024) {
        throw ApiException('Choose a cover photo under 4 MB.');
      }
      final bytes = await file.readAsBytes();
      if (mounted) setState(() => coverBytes = bytes);
    } catch (error) {
      if (mounted) notice(context, error);
    } finally {
      if (mounted) setState(() => choosingCover = false);
    }
  }

  ColorFilter get previewLook => switch (look) {
        'mono' => const ColorFilter.matrix([
            .299,
            .587,
            .114,
            0,
            0,
            .299,
            .587,
            .114,
            0,
            0,
            .299,
            .587,
            .114,
            0,
            0,
            0,
            0,
            0,
            1,
            0
          ]),
        'vivid' => const ColorFilter.matrix([
            1.25,
            -.18,
            -.04,
            0,
            0,
            -.09,
            1.12,
            -.04,
            0,
            0,
            -.09,
            -.18,
            1.30,
            0,
            0,
            0,
            0,
            0,
            1,
            0
          ]),
        'soft' => const ColorFilter.matrix([
            .81,
            .12,
            .02,
            0,
            14,
            .06,
            .87,
            .02,
            0,
            14,
            .06,
            .12,
            .78,
            0,
            14,
            0,
            0,
            0,
            1,
            0
          ]),
        _ => const ColorFilter.mode(Colors.transparent, BlendMode.srcOver),
      };

  Duration played = Duration.zero;
  DateTime? previousTick;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!waitingForPlay) open();
  }

  Future<void> open() async {
    VideoSource? opened;
    try {
      opened = await widget.streamSource?.call();
      if (opened != null) {
        try {
          await opened.controller
              .initialize()
              .timeout(const Duration(seconds: 12));
        } catch (_) {
          await opened.dispose();
          opened = null;
        }
      }
      if (opened == null) {
        opened = await VideoSource.fromBytes(await widget.load());
        await opened.controller.initialize();
      }
      final total = opened.controller.value.duration.inMilliseconds / 1000;
      if (total <= 0 || (widget.edit && total > 690)) {
        throw ApiException(
            'Choose a valid video under 11 minutes and 30 seconds.');
      }
      if (!mounted) {
        await opened.dispose();
        return;
      }
      setState(() {
        source = opened;
        start = double.tryParse('${widget.initial['start']}') ?? 0;
        end = double.tryParse('${widget.initial['end']}') ??
            math.min(total, 90.0);
        end = end.clamp(start + 0.01, total).toDouble();
        cover =
            start + (double.tryParse('${widget.initial['cover_time']}') ?? 0);
      });
      if (start > 0) await seek(start);
      if (!mounted) return;
      opened.controller.addListener(track);
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if ((widget.autoplay || requestedPlay) &&
          !widget.paused &&
          (lifecycle == null || lifecycle == AppLifecycleState.resumed)) {
        try {
          await opened.controller.play();
        } catch (_) {
          // Some platforms require tapping Play before audio can start.
        }
      }
    } catch (e) {
      if (opened != null) await opened.dispose();
      if (mounted)
        setState(() => error = 'Unable to open this video. Try an MP4 clip.');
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
    if (widget.edit &&
        c.value.isPlaying &&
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
    caption.dispose();
    widget.progress?.call(played.inSeconds);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = source?.controller;
    final body = controller == null
        ? Stack(fit: StackFit.expand, children: [
            if (widget.placeholder != null) widget.placeholder!,
            Center(
                child: waitingForPlay
                    ? FilledButton.icon(
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('Load video'),
                        onPressed: () {
                          setState(() {
                            waitingForPlay = false;
                            requestedPlay = true;
                          });
                          open();
                        },
                      )
                    : error == null
                        ? const CircularProgressIndicator.adaptive(
                            semanticsLabel: 'Loading video')
                        : Card(
                            child: TextButton.icon(
                                icon: const Icon(Icons.refresh),
                                label: const Text('Retry video'),
                                onPressed: () {
                                  setState(() => error = null);
                                  open();
                                }),
                          )),
          ])
        : ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: controller,
            builder: (context, value, _) {
              final length = value.duration.inMilliseconds / 1000;
              final position = (value.position.inMilliseconds / 1000)
                  .clamp(0.0, length)
                  .toDouble();
              final aspect = value.aspectRatio;
              final controls = Row(children: [
                IconButton(
                  tooltip: value.isPlaying ? 'Pause' : 'Play',
                  icon: Icon(value.isPlaying ? Icons.pause : Icons.play_arrow),
                  onPressed: () async {
                    if (value.isPlaying) {
                      await controller.pause();
                    } else {
                      if (widget.edit && (position < start || position >= end))
                        await seek(start);
                      if (!widget.edit && position >= length) await seek(0);
                      await controller.play();
                    }
                  },
                ),
                Expanded(
                    child:
                        Slider(value: position, max: length, onChanged: seek)),
                Text('${position.toStringAsFixed(1)} s'),
                if (!widget.edit)
                  IconButton(
                      tooltip: muted ? 'Unmute video' : 'Mute video',
                      icon: Icon(muted ? Icons.volume_off : Icons.volume_up),
                      onPressed: () async {
                        final value = !muted;
                        await controller.setVolume(value ? 0 : 1);
                        if (mounted) setState(() => muted = value);
                      }),
                if (!widget.edit)
                  PopupMenuButton<double>(
                      tooltip: 'Playback speed',
                      initialValue: speed,
                      icon: const Icon(Icons.speed_outlined),
                      itemBuilder: (_) => [
                            for (final rate in [0.75, 1.0, 1.25, 1.5, 2.0])
                              PopupMenuItem(
                                  value: rate, child: Text('${rate}×')),
                          ],
                      onSelected: (rate) async {
                        await controller.setPlaybackSpeed(rate);
                        if (mounted) setState(() => speed = rate);
                      }),
              ]);
              if (widget.embedded) {
                return Column(children: [
                  Expanded(
                      child: Center(
                          child: AspectRatio(
                              aspectRatio: aspect,
                              child: VideoPlayer(controller)))),
                  Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: controls),
                ]);
              }
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  AspectRatio(
                      aspectRatio: aspect,
                      child: widget.edit
                          ? Stack(fit: StackFit.expand, children: [
                              ColorFiltered(
                                  colorFilter: previewLook,
                                  child: VideoPlayer(controller)),
                              Positioned(
                                  bottom: 12,
                                  left: 22,
                                  right: 22,
                                  child: Column(children: [
                                    if (sticker != 'none')
                                      Text(
                                          clipStickers[sticker]!
                                              .split(' ')
                                              .first,
                                          style: TextStyle(
                                              color: switch (sticker) {
                                                'heart' =>
                                                  const Color(0xffff567b),
                                                'star' =>
                                                  const Color(0xffffca53),
                                                _ => const Color(0xff82e9d1),
                                              },
                                              fontSize: 26,
                                              fontWeight: FontWeight.bold)),
                                    if (caption.text.trim().isNotEmpty)
                                      Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 5),
                                          decoration: BoxDecoration(
                                              color: Colors.black87,
                                              borderRadius:
                                                  BorderRadius.circular(10)),
                                          child: Text(caption.text.trim(),
                                              maxLines: 3,
                                              overflow: TextOverflow.ellipsis,
                                              textAlign: TextAlign.center,
                                              style: const TextStyle(
                                                  color: Colors.white))),
                                  ])),
                            ])
                          : VideoPlayer(controller)),
                  controls,
                  if (widget.edit) ...[
                    const SizedBox(height: EchoSpace.md),
                    Text('Trim and cover',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: EchoSpace.sm),
                    Text(
                        'Clip ${start.toStringAsFixed(1)}–${end.toStringAsFixed(1)} s · cover ${cover.toStringAsFixed(1)} s'),
                    RangeSlider(
                      values: RangeValues(start, end),
                      max: length,
                      onChanged: (range) {
                        if (range.end - range.start < 0.1 ||
                            range.end - range.start > 90 ||
                            range.start > 600) return;
                        setState(() {
                          start = range.start;
                          end = range.end;
                          cover = cover
                              .clamp(start, math.max(start, end - 0.1))
                              .toDouble();
                        });
                      },
                      onChangeEnd: (range) => seek(range.start),
                    ),
                    OutlinedButton.icon(
                      onPressed: position >= start && position < end
                          ? () => setState(() {
                                cover = position;
                                coverBytes = null;
                              })
                          : null,
                      icon: const Icon(Icons.image_outlined),
                      label: const Text('Use current frame as cover'),
                    ),
                    OutlinedButton.icon(
                        onPressed: choosingCover ? null : chooseCover,
                        icon: const Icon(Icons.photo_library_outlined),
                        label: const Text('Choose cover photo')),
                    if (coverBytes != null)
                      Align(
                          alignment: Alignment.centerLeft,
                          child: Image.memory(coverBytes!,
                              height: 86,
                              cacheHeight: 190,
                              fit: BoxFit.contain)),
                    const SizedBox(height: EchoSpace.md),
                    Text('Video appearance',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: EchoSpace.sm),
                    DropdownButtonFormField<String>(
                        value: look,
                        decoration:
                            const InputDecoration(labelText: 'Video filter'),
                        items: [
                          for (final item in clipLooks.entries)
                            DropdownMenuItem(
                                value: item.key, child: Text(item.value))
                        ],
                        onChanged: (value) {
                          if (value != null) setState(() => look = value);
                        }),
                    const SizedBox(height: EchoSpace.sm),
                    DropdownButtonFormField<String>(
                        value: sticker,
                        decoration: const InputDecoration(labelText: 'Sticker'),
                        items: [
                          for (final item in clipStickers.entries)
                            DropdownMenuItem(
                                value: item.key, child: Text(item.value))
                        ],
                        onChanged: (value) {
                          if (value != null) setState(() => sticker = value);
                        }),
                    const SizedBox(height: EchoSpace.sm),
                    TextField(
                        controller: caption,
                        maxLength: 140,
                        minLines: 2,
                        maxLines: 4,
                        decoration: const InputDecoration(
                            labelText: 'On-video caption'),
                        onChanged: (_) => setState(() {})),
                    FilledButton(
                      onPressed: choosingCover
                          ? null
                          : () => Navigator.pop(context, <String, dynamic>{
                                'start': start.toStringAsFixed(3),
                                'end': end.toStringAsFixed(3),
                                'cover_time':
                                    (cover - start).toStringAsFixed(3),
                                'video_filter': look,
                                'sticker': sticker,
                                'video_caption': caption.text.trim(),
                                if (coverBytes != null)
                                  'cover_bytes': coverBytes,
                              }),
                      child: const Text('Use clip'),
                    ),
                  ]
                ],
              );
            },
          );
    return widget.embedded
        ? body
        : Frame(
            title: widget.edit ? 'Edit video' : 'Video',
            child: body,
          );
  }
}
