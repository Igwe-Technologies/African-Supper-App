import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../ui.dart';
import 'clip.dart';

Json? postVideo(Json post) {
  for (final media in rows(post['media'])) {
    if (media['kind'] == 'video' && media['path'] is String) return media;
  }
  return null;
}

class VideoFeedPage extends StatefulWidget {
  const VideoFeedPage({
    super.key, required this.api, required this.posts, required this.startId,
    this.nextPage, this.onWatched,
  });
  final SankofaApi api;
  final List<Json> posts;
  final String startId;
  final String? nextPage;
  final void Function(String id, int seconds)? onWatched;

  @override
  State<VideoFeedPage> createState() => _VideoFeedState();
}

class _VideoFeedState extends State<VideoFeedPage> {
  late final videos = widget.posts.where((post) => postVideo(post) != null).toList();
  late int index = videos.indexWhere((post) => post['id'] == widget.startId).clamp(0, videos.length).toInt();
  late final controller = PageController(initialPage: index);
  late String? nextPage = widget.nextPage;
  bool loading = false;
  String? error;
  final visited = <String>{};

  @override
  void initState() {
    super.initState();
    if (index >= videos.length - 2) unawaited(loadMore());
  }

  Future<void> loadMore() async {
    if (loading || nextPage == null) return;
    setState(() { loading = true; error = null; });
    try {
      for (var page = 0; page < 4 && nextPage != null; page++) {
        final path = nextPage!;
        if (visited.contains(path)) {
          setState(() => nextPage = null);
          break;
        }
        final data = obj(await widget.api.request(path));
        if (!mounted) return;
        visited.add(path);
        final seen = videos.map((v) => v['id']).toSet();
        final added = rows(data).where((post) => postVideo(post) != null && seen.add(post['id'])).toList();
        setState(() {
          videos.addAll(added);
          nextPage = data['next'] as String?;
        });
        if (added.isNotEmpty) break;
      }
    } catch (_) {
      if (mounted) setState(() => error = 'Couldn’t load more videos.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void move(int step) {
    final target = index + step;
    if (target < 0 || target >= videos.length) return;
    controller.animateToPage(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Frame(
    title: 'Videos',
    actions: [
      IconButton(tooltip: 'Previous video', onPressed: index > 0 ? () => move(-1) : null,
        icon: const Icon(Icons.keyboard_arrow_up)),
      IconButton(tooltip: 'Next video', onPressed: index + 1 < videos.length ? () => move(1) : null,
        icon: const Icon(Icons.keyboard_arrow_down)),
    ],
    child: Column(children: [
      if (videos.isEmpty)
        const Expanded(child: Center(child: Text('No videos available.')))
      else
        Expanded(child: PageView.builder(
        controller: controller,
        scrollDirection: Axis.vertical,
        itemCount: videos.length,
        onPageChanged: (value) {
          setState(() => index = value);
          if (value >= videos.length - 2) unawaited(loadMore());
        },
        itemBuilder: (context, i) {
          final post = videos[i];
          if (i != index) return const SizedBox.expand();
          final media = postVideo(post)!;
          return Column(children: [
            Expanded(child: ClipPage(
              key: ValueKey(post['id']),
              load: () => widget.api.download(media['path'] as String),
              embedded: true,
              autoplay: true,
              progress: (seconds) => widget.onWatched?.call(post['id'] as String, seconds),
            )),
            if ('${post['body'] ?? ''}'.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text('${post['body']}', maxLines: 3, overflow: TextOverflow.ellipsis),
              ),
          ]);
        },
      )),
      if (loading)
        const LinearProgressIndicator()
      else if (index == videos.length - 1 && nextPage != null)
        TextButton(onPressed: loadMore, child: Text(error == null ? 'Find more videos' : 'Retry loading videos')),
      if (videos.isNotEmpty) Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(videos.length == 1 && nextPage == null ? 'One video' : 'Swipe up or down to browse'),
      ),
    ]),
  );
}
