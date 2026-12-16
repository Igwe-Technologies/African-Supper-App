import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../api.dart';
import '../ui.dart';
import 'save_video.dart';

class EchoImage extends StatefulWidget {
  const EchoImage(
      {super.key,
      required this.api,
      required this.path,
      required this.cachePublic,
      required this.fit,
      this.decodeWidth});
  final SankofaApi api;
  final String path;
  final bool cachePublic;
  final BoxFit fit;
  final int? decodeWidth;

  @override
  State<EchoImage> createState() => _EchoImageState();
}

class _EchoImageState extends State<EchoImage> {
  late Future<Uint8List> bytes = load();
  Future<Uint8List> load() =>
      widget.api.communityMedia(widget.path, public: widget.cachePublic);

  @override
  void didUpdateWidget(covariant EchoImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path ||
        oldWidget.cachePublic != widget.cachePublic) bytes = load();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
        future: bytes,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator.adaptive());
          }
          if (!snapshot.hasData) {
            return Center(
                child: IconButton(
                    tooltip: 'Retry loading picture',
                    onPressed: () => setState(() => bytes = load()),
                    icon: const Icon(Icons.refresh)));
          }
          return Image.memory(snapshot.data!,
              width: double.infinity,
              height: double.infinity,
              cacheWidth: widget.decodeWidth,
              fit: widget.fit,
              semanticLabel: 'Echo picture',
              errorBuilder: (_, __, ___) =>
                  const Icon(Icons.broken_image_outlined));
        },
      );
}

class CommunityMedia extends StatelessWidget {
  const CommunityMedia(
      {super.key,
      required this.api,
      required this.media,
      required this.cachePublic,
      this.onPhoto,
      this.onVideo});
  final SankofaApi api;
  final List<Json> media;
  final bool cachePublic;
  final ValueChanged<int>? onPhoto;
  final VoidCallback? onVideo;

  Widget tile(Json item, int index, int overflow) {
    final video = item['kind'] == 'video';
    final preview = item['cover_path'] as String? ??
        (video ? null : item['path'] as String?);
    return InkWell(
      onTap: video ? onVideo : () => onPhoto?.call(index),
      child: Stack(fit: StackFit.expand, children: [
        ColoredBox(
            color: Colors.black87,
            child: preview == null
                ? null
                : EchoImage(
                    api: api,
                    path: preview,
                    cachePublic: cachePublic,
                    fit: BoxFit.contain,
                    decodeWidth: 720)),
        if (video)
          const Center(
              child: CircleAvatar(
                  backgroundColor: Colors.black54,
                  foregroundColor: Colors.white,
                  radius: 24,
                  child: Icon(Icons.play_arrow_rounded,
                      semanticLabel: 'Play video'))),
        if (overflow > 0)
          ColoredBox(
              color: Colors.black54,
              child: Center(
                  child: Text('+$overflow',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 30,
                          fontWeight: FontWeight.bold)))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = media.length;
    if (count == 0) return const SizedBox.shrink();
    if (count == 1) {
      final item = media.single;
      final video = item['kind'] == 'video';
      final preview = item['cover_path'] as String? ??
          (video ? null : item['path'] as String?);
      return _FullDimensionPreview(
        api: api,
        path: preview,
        cachePublic: cachePublic,
        video: video,
        onTap: video ? onVideo : () => onPhoto?.call(0),
      );
    }
    final indices = List.generate(count.clamp(1, 4), (i) => i);
    if (count > indices.length) {
      final video = media.indexWhere((item) => item['kind'] == 'video');
      // Keep a video playable and reserve the overflow tile for the photo gallery.
      if (video == 3) indices[3] = 2;
      if (video >= 3) indices[2] = video;
    }
    final items = [
      for (final (position, index) in indices.indexed)
        tile(media[index], index, position == 3 ? count - indices.length : 0),
    ];
    Widget row(List<Widget> children) => Row(children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(width: 2),
            Expanded(child: children[i]),
          ],
        ]);
    final content = switch (count) {
      1 => items[0],
      2 => row(items),
      3 => row([
          items[0],
          Column(children: [
            Expanded(child: items[1]),
            const SizedBox(height: 2),
            Expanded(child: items[2])
          ])
        ]),
      _ => Column(children: [
          Expanded(child: row(items.take(2).toList())),
          const SizedBox(height: 2),
          Expanded(child: row(items.skip(2).toList()))
        ]),
    };
    return AspectRatio(aspectRatio: 1.35, child: content);
  }
}

class _FullDimensionPreview extends StatefulWidget {
  const _FullDimensionPreview({
    required this.api,
    required this.path,
    required this.cachePublic,
    required this.video,
    required this.onTap,
  });

  final SankofaApi api;
  final String? path;
  final bool cachePublic, video;
  final VoidCallback? onTap;

  @override
  State<_FullDimensionPreview> createState() => _FullDimensionPreviewState();
}

class _FullDimensionPreviewState extends State<_FullDimensionPreview> {
  late Future<({Uint8List bytes, double ratio})?> image = load();

  Future<({Uint8List bytes, double ratio})?> load() async {
    final path = widget.path;
    if (path == null) return null;
    final bytes = await widget.api.communityMedia(
      path,
      public: widget.cachePublic,
    );
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 720);
    try {
      final frame = await codec.getNextFrame();
      final ratio = frame.image.width / frame.image.height;
      frame.image.dispose();
      return (bytes: bytes, ratio: ratio);
    } finally {
      codec.dispose();
    }
  }

  @override
  void didUpdateWidget(covariant _FullDimensionPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path ||
        oldWidget.cachePublic != widget.cachePublic) {
      image = load();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: image,
        builder: (context, snapshot) {
          final data = snapshot.data;
          if (snapshot.connectionState != ConnectionState.done ||
              (widget.path != null && data == null && !snapshot.hasError)) {
            return const SizedBox(
              height: 220,
              child: Center(child: CircularProgressIndicator.adaptive()),
            );
          }
          if (snapshot.hasError) {
            return SizedBox(
              height: 220,
              child: Center(
                child: IconButton(
                  tooltip: 'Retry loading picture',
                  onPressed: () => setState(() => image = load()),
                  icon: const Icon(Icons.refresh),
                ),
              ),
            );
          }
          return LayoutBuilder(builder: (context, constraints) {
            final maxWidth = constraints.maxWidth;
            final maxHeight = (MediaQuery.sizeOf(context).height * 0.72)
                .clamp(240.0, 680.0)
                .toDouble();
            final ratio = data?.ratio ?? 4 / 3;
            final height = (maxWidth / ratio).clamp(1.0, maxHeight).toDouble();
            final width = (height * ratio).clamp(1.0, maxWidth).toDouble();
            return Center(
              child: InkWell(
                onTap: widget.onTap,
                child: SizedBox(
                  width: width,
                  height: height,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(
                        color: Colors.black87,
                        child: data == null
                            ? null
                            : Image.memory(
                                data.bytes,
                                cacheWidth: 960,
                                fit: BoxFit.contain,
                                semanticLabel: widget.video
                                    ? 'Echo video preview'
                                    : 'Echo picture',
                              ),
                      ),
                      if (widget.video)
                        const Center(
                          child: CircleAvatar(
                            backgroundColor: Colors.black54,
                            foregroundColor: Colors.white,
                            radius: 24,
                            child: Icon(Icons.play_arrow_rounded),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          });
        },
      );
}

class EchoGallery extends StatefulWidget {
  const EchoGallery(
      {super.key,
      required this.api,
      required this.media,
      required this.start,
      required this.cachePublic});
  final SankofaApi api;
  final List<Json> media;
  final int start;
  final bool cachePublic;

  @override
  State<EchoGallery> createState() => _EchoGalleryState();
}

class _EchoGalleryState extends State<EchoGallery> {
  late int index = widget.start;
  late final controller = PageController(initialPage: index);
  bool zoomed = false, exporting = false;
  double? exportProgress;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> export({required bool share, bool offline = false}) async {
    final media = widget.media[index];
    final path = media['download_path'];
    if (path is! String) return;
    setState(() {
      exporting = true;
      exportProgress = null;
    });
    await attempt(context, () async {
      void progress(double? fraction) {
        if (mounted && exporting) setState(() => exportProgress = fraction);
      }

      final filename = 'echo-${media['id']}.jpg';
      if (offline) {
        await widget.api.keepEchoMedia(
            path,
            {
              'file_name': filename,
              'content_type': 'image/jpeg',
            },
            onProgress: progress);
        if (mounted)
          notice(context, 'Picture available offline in Chat downloads.');
        return;
      }
      final bytes = await widget.api.download(path, onProgress: progress);
      if (!mounted) return;
      if (share) {
        final box = context.findRenderObject() as RenderBox?;
        await Share.shareXFiles(
            [XFile.fromData(bytes, mimeType: 'image/jpeg', name: filename)],
            fileNameOverrides: [filename],
            sharePositionOrigin:
                box == null ? null : box.localToGlobal(Offset.zero) & box.size);
      } else {
        await saveMedia(bytes, filename, 'image/jpeg');
      }
    });
    if (mounted) setState(() => exporting = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text('${index + 1} of ${widget.media.length}'),
          actions: [
            if (widget.media[index]['download_path'] is String) ...[
              if (widget.api.canOpenOffline)
                IconButton(
                  tooltip: 'Keep picture offline',
                  icon: const Icon(Icons.offline_pin_outlined),
                  onPressed: exporting
                      ? null
                      : () => export(share: false, offline: true),
                ),
              IconButton(
                  tooltip: 'Download picture',
                  icon: const Icon(Icons.download_outlined),
                  onPressed: exporting ? null : () => export(share: false)),
              IconButton(
                  tooltip: 'Share picture',
                  icon: const Icon(Icons.share_outlined),
                  onPressed: exporting ? null : () => export(share: true)),
            ],
          ],
        ),
        body: Column(children: [
          if (exporting)
            LinearProgressIndicator(
                value: exportProgress,
                semanticsLabel: 'Preparing picture export'),
          Expanded(
              child: PageView.builder(
            controller: controller,
            physics: zoomed ? const NeverScrollableScrollPhysics() : null,
            itemCount: widget.media.length,
            onPageChanged: (value) => setState(() {
              index = value;
              zoomed = false;
            }),
            itemBuilder: (context, i) => ZoomPicture(
              key: ValueKey(widget.media[i]['id']),
              onZoom: (active) {
                if (i == index && mounted && zoomed != active)
                  setState(() => zoomed = active);
              },
              child: EchoImage(
                  api: widget.api,
                  path: widget.media[i]['path'] as String,
                  cachePublic: widget.cachePublic,
                  fit: BoxFit.contain),
            ),
          )),
        ]),
      );
}

class ZoomPicture extends StatefulWidget {
  const ZoomPicture({super.key, required this.child, required this.onZoom});
  final Widget child;
  final ValueChanged<bool> onZoom;
  @override
  State<ZoomPicture> createState() => _ZoomPictureState();
}

class _ZoomPictureState extends State<ZoomPicture> {
  final transform = TransformationController();
  Offset focalPoint = Offset.zero;

  bool get zoomed => transform.value.getMaxScaleOnAxis() > 1.01;
  void toggle() {
    final point = focalPoint;
    transform.value = zoomed
        ? Matrix4.identity()
        : (Matrix4.identity()
          ..translate(-point.dx * 1.5, -point.dy * 1.5)
          ..scale(2.5));
    widget.onZoom(zoomed);
  }

  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        onDoubleTapDown: (details) => focalPoint = details.localPosition,
        onDoubleTap: toggle,
        child: InteractiveViewer(
          transformationController: transform,
          minScale: 1,
          maxScale: 5,
          onInteractionUpdate: (_) => widget.onZoom(zoomed),
          onInteractionEnd: (_) => widget.onZoom(zoomed),
          child: SizedBox.expand(child: widget.child),
        ),
      );
}
