import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import '../api.dart';
import '../ui.dart';
import 'clip.dart';
import 'save_video.dart';
import 'gallery.dart';
import 'echo_updates.dart';
import 'video_source.dart';
import 'package:share_plus/share_plus.dart';
import '../screens/community.dart' show StatusViewersPage, recordStoryView;

Json? postVideo(Json post) {
  for (final media in rows(post['media'])) {
    if (media['kind'] == 'video' && media['path'] is String) return media;
  }
  return null;
}

typedef VideoAction = Future<void> Function(BuildContext context, Json post);

class VideoFeedPage extends StatefulWidget {
  const VideoFeedPage({
    super.key,
    required this.api,
    required this.posts,
    required this.startId,
    this.nextPage,
    this.onWatched,
    this.story = false,
    this.onComments,
    this.onShare,
    this.onStoryReply,
  });
  final SankofaApi api;
  final List<Json> posts;
  final String startId;
  final String? nextPage;
  final bool story;
  final VideoAction? onComments, onShare, onStoryReply;
  final void Function(String id, int seconds)? onWatched;

  @override
  State<VideoFeedPage> createState() => _VideoFeedState();
}

class _VideoFeedState extends State<VideoFeedPage> {
  late final videos =
      widget.posts.where((post) => postVideo(post) != null).toList();
  late int index = videos
      .indexWhere((post) => post['id'] == widget.startId)
      .clamp(0, videos.length)
      .toInt();
  late final controller = PageController(initialPage: index);
  late String? nextPage = widget.nextPage;
  bool loading = false;
  String? error;
  final visited = <String>{};
  final liking = <String>{};
  final openedStatuses = <String>{};
  final followingChanges = <String>{};
  final followStatus = <String, ({bool following, bool allowed})>{};
  bool actionOpen = false, changingReEcho = false;
  double? downloadProgress;
  late final updates = EchoUpdates(widget.api, refreshEcho);

  Future<void> refreshEcho(String id) async {
    try {
      final result = obj(await widget.api.request('$collection/$id/'));
      result.remove('reposted_by');
      updatePost(id, result);
    } on ApiException catch (error) {
      if ([403, 404].contains(error.status))
        updatePost(id, {'unavailable': true});
    }
  }

  Future<void> toggleReEcho(Json post) async {
    if (changingReEcho) return;
    setState(() => changingReEcho = true);
    final id = post['id'] as String;
    final remove = post['reposted_by_me'] == true;
    await attempt(context, () async {
      final response = obj(await widget.api.request('$collection/$id/repost/',
          method: remove ? 'DELETE' : 'POST'));
      updatePost(
          id, {'reposted_by_me': !remove, 'repost_count': response['count']});
    });
    if (mounted) setState(() => changingReEcho = false);
  }

  String get collection => widget.story ? 'stories' : 'social/posts';
  String? authorOf(Json post) => (post['author'] ?? post['owner']) as String?;
  bool isOwner(Json post) => authorOf(post) == widget.api.userId;

  @override
  void initState() {
    super.initState();
    if (videos.isNotEmpty) beginViewing(videos[index]);
    if (index >= videos.length - 2) unawaited(loadMore());
  }

  void beginViewing(Json post) {
    final id = post['id'] as String;
    if (widget.story) {
      if (!isOwner(post) && openedStatuses.add(id))
        unawaited(recordStoryView(widget.api, id));
    } else {
      updates.watch([post]);
      unawaited(loadFollow(post));
    }
  }

  Future<void> loadMore() async {
    if (loading || nextPage == null) return;
    setState(() {
      loading = true;
      error = null;
    });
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
        final added = rows(data)
            .where((post) => postVideo(post) != null && seen.add(post['id']))
            .toList();
        setState(() {
          videos.addAll(added);
          nextPage = data['next'] as String?;
        });
        if (added.isNotEmpty) {
          unawaited(loadFollow(videos[index]));
          break;
        }
      }
    } catch (_) {
      if (mounted) setState(() => error = 'Couldn’t load more videos.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> loadFollow(Json post, {bool refresh = false}) async {
    final author = authorOf(post);
    if (author == null ||
        isOwner(post) ||
        (!refresh && followStatus.containsKey(author))) return;
    try {
      final result = obj(await widget.api.request('social/follow/$author/'));
      if (mounted)
        setState(() => followStatus[author] = (
              following: result['following'] == true,
              allowed: result['can_follow'] == true
            ));
    } catch (_) {
      if (mounted) setState(() => followStatus.remove(author));
    }
  }

  Future<void> toggleFollow(Json post, String author) async {
    final status = followStatus[author];
    if (status == null || followingChanges.contains(author)) return;
    setState(() => followingChanges.add(author));
    try {
      await widget.api.request('social/follow/$author/',
          method: status.following ? 'DELETE' : 'POST');
      if (mounted)
        setState(() => followStatus[author] =
            (following: !status.following, allowed: status.allowed));
    } catch (e) {
      if (mounted) notice(context, e);
    } finally {
      if (mounted) {
        await loadFollow(post, refresh: true);
        if (mounted) setState(() => followingChanges.remove(author));
      }
    }
  }

  void updatePost(String id, Json changes) {
    if (!mounted) return;
    final position = videos.indexWhere((item) => item['id'] == id);
    if (position >= 0)
      setState(() => videos[position] = {...videos[position], ...changes});
  }

  Future<void> toggleLike(Json post) async {
    final id = post['id'] as String;
    if (liking.contains(id)) return;
    final key = widget.story ? 'reacted_by_me' : 'liked_by_me';
    final enabled = post[key] != true;
    final endpoint = widget.story ? 'react' : 'like';
    setState(() => liking.add(id));
    try {
      final result = obj(await widget.api.request('$collection/$id/$endpoint/',
          method: enabled ? 'POST' : 'DELETE'));
      updatePost(id, {
        key: enabled,
        if (result.containsKey('count')) 'like_count': result['count']
      });
    } catch (e) {
      if (mounted) notice(context, e);
    } finally {
      if (mounted) setState(() => liking.remove(id));
    }
  }

  Future<void> openAction(Future<void> Function() action) async {
    if (actionOpen) return;
    setState(() {
      actionOpen = true;
      downloadProgress = null;
    });
    await attempt(context, action);
    if (mounted) setState(() => actionOpen = false);
  }

  Future<void> saveCopy(Json post, String path, {bool share = false}) async {
    try {
      final bytes = await widget.api.download(path,
          timeout: const Duration(seconds: 150), onProgress: (value) {
        if (mounted && actionOpen) setState(() => downloadProgress = value);
      });
      if (!mounted) return;
      final filename = 'echo-${post['id']}.mp4';
      if (share) {
        final box = context.findRenderObject() as RenderBox?;
        await Share.shareXFiles(
            [XFile.fromData(bytes, mimeType: 'video/mp4', name: filename)],
            fileNameOverrides: [filename],
            sharePositionOrigin:
                box == null ? null : box.localToGlobal(Offset.zero) & box.size);
      } else if (await saveVideo(bytes, filename) && mounted) {
        notice(context, 'Video download started.');
      }
    } on ApiException catch (e) {
      if (e.status != 403 && e.status != 404) rethrow;
      final media = rows(post['media'])
          .map((item) => item['download_path'] == path
              ? {...item, 'download_path': null}
              : item)
          .toList();
      updatePost(post['id'] as String, {'media': media});
      throw ApiException('This video can no longer be downloaded.');
    }
  }

  Widget videoDetails(Json post, Json media) {
    final id = post['id'] as String;
    final mine = isOwner(post);
    final author = authorOf(post);
    final creator = obj(post['creator']);
    final redistributor = obj(post['reposted_by']);
    final displayReEcho = redistributor['user_id'] == widget.api.userId
        ? 'You'
        : personName(redistributor);
    final reEchoed = post['reposted_by_me'] == true;
    final follow = followStatus[author];
    final liked = post[widget.story ? 'reacted_by_me' : 'liked_by_me'] == true;
    final downloadPath = media['download_path'];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (redistributor.isNotEmpty)
          Text('$displayReEcho ${EchoWords.reEchoed} this video.'),
        Row(children: [
          PhotoAvatar(api: widget.api, person: creator, size: 30),
          const SizedBox(width: 8),
          Expanded(
              child: Text(mine ? 'You' : personName(creator),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.bold))),
          if (!mine &&
              author != null &&
              follow != null &&
              (follow.allowed || follow.following))
            TextButton(
              onPressed: followingChanges.contains(author)
                  ? null
                  : () => toggleFollow(post, author),
              child: Text(follow.following ? 'Unfollow' : 'Follow'),
            ),
        ]),
        if ('${post['body'] ?? ''}'.trim().isNotEmpty)
          Text('${post['body']}', maxLines: 2, overflow: TextOverflow.ellipsis),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (widget.story && mine)
            IconButton(
                tooltip: 'Viewers and likes',
                icon: const Icon(Icons.visibility_outlined),
                onPressed: () => go(
                    context,
                    StatusViewersPage(
                        api: widget.api, id: post['id'] as String))),
          if (!widget.story || !mine) ...[
            IconButton(
              tooltip: liked ? 'Unlike' : 'Like',
              onPressed: liking.contains(id) ? null : () => toggleLike(post),
              icon: Icon(liked ? Icons.favorite : Icons.favorite_border,
                  color: liked ? Theme.of(context).colorScheme.primary : null),
            ),
            if (!widget.story) Text('${post['like_count'] ?? 0}'),
          ],
          if (!widget.story && widget.onComments != null) ...[
            IconButton(
              tooltip: 'Comments',
              onPressed: actionOpen
                  ? null
                  : () => openAction(() async {
                        await widget.onComments!(context, post);
                        if (!mounted) return;
                        final result =
                            obj(await widget.api.request('$collection/$id/'));
                        updatePost(id, result);
                      }),
              icon: const Icon(Icons.chat_bubble_outline),
            ),
            Text('${post['comment_count'] ?? 0}'),
          ],
          if (widget.story &&
              !mine &&
              creator['can_message'] == true &&
              widget.onStoryReply != null)
            IconButton(
              tooltip: 'Reply privately',
              onPressed: actionOpen
                  ? null
                  : () => openAction(() => widget.onStoryReply!(context, post)),
              icon: const Icon(Icons.reply),
            ),
          if (!widget.story && !mine && post['audience'] != 'private') ...[
            IconButton(
                tooltip: reEchoed ? EchoWords.undoReEcho : EchoWords.reEcho,
                onPressed: changingReEcho ? null : () => toggleReEcho(post),
                icon: Icon(Icons.repeat_rounded,
                    color: reEchoed
                        ? Theme.of(context).colorScheme.secondary
                        : null)),
            Text('${post['repost_count'] ?? 0}'),
          ],
          if (!widget.story &&
              post['audience'] != 'private' &&
              widget.onShare != null)
            IconButton(
              tooltip: 'Share video',
              onPressed: actionOpen
                  ? null
                  : () => openAction(() => widget.onShare!(context, post)),
              icon: const Icon(Icons.ios_share),
            ),
          if (downloadPath is String && widget.api.canOpenOffline)
            IconButton(
              tooltip: 'Keep video offline',
              icon: const Icon(Icons.offline_pin_outlined),
              onPressed: actionOpen
                  ? null
                  : () => openAction(() async {
                        await widget.api.keepEchoMedia(downloadPath, {
                          'file_name': 'echo-${post['id']}.mp4',
                          'content_type': 'video/mp4',
                          'echo_id': post['id'],
                          'duration_seconds': media['duration_seconds'],
                        }, onProgress: (value) {
                          if (mounted && actionOpen)
                            setState(() => downloadProgress = value);
                        });
                        if (mounted)
                          notice(context,
                              'Video available offline in Chat downloads.');
                      }),
            ),
          if (downloadPath is String) ...[
            IconButton(
              tooltip: 'Download video',
              onPressed: actionOpen
                  ? null
                  : () => openAction(() => saveCopy(post, downloadPath)),
              icon: const Icon(Icons.download_outlined),
            ),
            IconButton(
                tooltip: 'Share watermarked video',
                onPressed: actionOpen
                    ? null
                    : () => openAction(
                        () => saveCopy(post, downloadPath, share: true)),
                icon: const Icon(Icons.video_file_outlined)),
          ],
        ]),
      ]),
    );
  }

  void move(int step) {
    final target = index + step;
    if (target < 0 || target >= videos.length) return;
    if (EchoMotion.reduced(context)) {
      controller.jumpToPage(target);
    } else {
      controller.animateToPage(target,
          duration: EchoMotion.standard, curve: Curves.easeOut);
    }
  }

  @override
  void dispose() {
    if (!widget.story) updates.dispose();
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Frame(
        title: 'Videos',
        actions: [
          IconButton(
              tooltip: 'Previous video',
              onPressed: index > 0 ? () => move(-1) : null,
              icon: const Icon(Icons.keyboard_arrow_up)),
          IconButton(
              tooltip: 'Next video',
              onPressed: index + 1 < videos.length ? () => move(1) : null,
              icon: const Icon(Icons.keyboard_arrow_down)),
        ],
        child: Column(children: [
          if (actionOpen)
            LinearProgressIndicator(
                value: downloadProgress,
                semanticsLabel: 'Preparing video action'),
          if (videos.isEmpty)
            const Expanded(child: Center(child: Text('No videos available.')))
          else
            Expanded(
                child: PageView.builder(
              controller: controller,
              scrollDirection: Axis.vertical,
              itemCount: videos.length,
              onPageChanged: (value) {
                setState(() => index = value);
                beginViewing(videos[value]);
                if (value >= videos.length - 2) unawaited(loadMore());
              },
              itemBuilder: (context, i) {
                final post = videos[i];
                if (i != index) return const SizedBox.expand();
                final media = postVideo(post)!;
                if (post['unavailable'] == true)
                  return const Center(child: Text(EchoWords.unavailable));
                final canCache = !widget.story && post['audience'] == 'public';
                return Column(children: [
                  Expanded(
                      child: ClipPage(
                    key: ValueKey(post['id']),
                    load: () => widget.api.communityMedia(
                        media['path'] as String,
                        public: canCache),
                    streamSource: kIsWeb
                        ? null
                        : () async {
                            final path = media['path'] as String;
                            final saved = canCache
                                ? await widget.api.savedCommunityMedia(path)
                                : null;
                            if (saved != null)
                              return VideoSource.fromBytes(saved);
                            if (!widget.api.signedIn) return null;
                            final location = widget.api.playbackAddress(path);
                            return VideoSource.stream(
                                location.uri, location.headers);
                          },
                    placeholder: media['cover_path'] is String
                        ? EchoImage(
                            api: widget.api,
                            path: media['cover_path'] as String,
                            cachePublic: canCache,
                            fit: BoxFit.contain,
                            decodeWidth: 480)
                        : null,
                    embedded: true,
                    autoplay: widget.api.autoplay && !widget.api.dataSaver,
                    loadOnDemand: widget.api.dataSaver,
                    paused: actionOpen,
                    progress: (seconds) =>
                        widget.onWatched?.call(post['id'] as String, seconds),
                  )),
                  if (authorOf(post) != null)
                    videoDetails(post, media)
                  else if ('${post['body'] ?? ''}'.isNotEmpty)
                    Text('${post['body']}'),
                ]);
              },
            )),
          if (loading)
            const LinearProgressIndicator()
          else if (index == videos.length - 1 && nextPage != null)
            TextButton(
                onPressed: loadMore,
                child: Text(error == null
                    ? 'Find more videos'
                    : 'Retry loading videos')),
          if (videos.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(videos.length == 1 && nextPage == null
                  ? 'One video'
                  : 'Swipe up or down to browse'),
            ),
        ]),
      );
}
