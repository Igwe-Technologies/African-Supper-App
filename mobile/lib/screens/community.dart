import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import '../community/video_feed.dart';
import '../community/composer.dart';
import '../community/echo_cards.dart';
import '../community/echo_updates.dart';
import '../community/gallery.dart';
import '../api.dart';
import '../ui.dart';
import 'people.dart';

String countLabel(dynamic value, String singular, String plural) =>
    '${compactCount(value)} ${value == 1 ? singular : plural}';

String compactCount(dynamic value) {
  final count = value is num ? value : 0;
  if (count < 1000) return '$count';
  final scale = count >= 1000000 ? 1000000 : 1000;
  final shortened = (count / scale).toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');
  return '$shortened${scale == 1000 ? 'K' : 'M'}';
}

const reportCategories = {
  'spam': 'Spam', 'harassment': 'Harassment', 'scam': 'Scam or impersonation',
  'unsafe': 'Unsafe content', 'privacy': 'Privacy violation', 'other': 'Other',
};

Future<void> report(BuildContext c, SankofaApi api, String type, String id) async {
  final sent = await edit(c,
    title: type == 'post' ? EchoWords.reportEcho : 'Report ${type == 'user' ? 'account' : type}',
    action: 'Send report',
    description: 'The moderation team can see your report and the item you select.',
    fields: const [
      Field('category', 'Reason', initial: 'other', options: reportCategories),
      Field('reason', 'Context for the moderators', max: 1000, lines: 5, required: false),
    ],
    save: (d) async {
      final reason = d['reason'] as String;
    await api.request('moderation/reports/', method: 'POST', data: {
      ...d,
      'reason': reason.isEmpty ? reportCategories[d['category']] ?? 'Other' : reason,
      'target_type': type,
      'target_id': id,
    });
    },
  );
  if (sent && c.mounted) notice(c, 'Report sent. Track it in My reports.');
}

Future<void> recordPostActivity(SankofaApi api, String id, String event, {int seconds = 0}) async {
  try {
    await api.request('social/posts/$id/activity/', method: 'POST',
        data: {'event': event, 'watch_seconds': seconds.clamp(0, 90)});
  } catch (_) {
    // Metrics must not interrupt viewing or sharing.
  }
}

String postLink(SankofaApi api, String id) => '${api.resolve('').origin}/community/echoes/$id/';

String? sharedPostId(Uri uri, SankofaApi api) {
  final parts = uri.pathSegments.where((p) => p.isNotEmpty).toList();
  final pattern = RegExp(r'^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$');
  if (uri.scheme == 'sankofa' && uri.host == 'post' && parts.length == 1 &&
      pattern.hasMatch(parts.first)) return parts.first;
  if ((uri.scheme == 'https' || uri.scheme == 'http') && parts.length == 3 &&
      parts[0] == 'community' && ['posts', 'echoes'].contains(parts[1]) &&
      pattern.hasMatch(parts.last) && uri.origin == api.resolve('').origin) return parts.last;
  return null;
}

class CommunityPage extends StatefulWidget {
  const CommunityPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<CommunityPage> createState() => _CommunityState();
}

class _CommunityState extends State<CommunityPage> {
  String tab = 'discover';
  final list = GlobalKey<PageListState>();
  bool get stories => tab == 'stories';
  late final EchoUpdates updates = EchoUpdates(widget.api, updateEcho);
  final pending = <String>{};

  Future<void> updateEcho(String id) async {
    if (stories || !pending.add(id)) return;
    try {
      final updated = obj(await widget.api.request('social/posts/$id/'));
      if (mounted && !stories) {
        // The detail API omits the feed's redistributor and ordering.
        updated.remove('reposted_by');
        list.currentState?.updateItem(id, updated);
      }
    } on ApiException catch (error) {
      if (mounted && [403, 404].contains(error.status)) list.currentState?.updateItem(id, null);
    } finally { pending.remove(id); }
  }

  @override
  void dispose() {
    updates.dispose();
    super.dispose();
  }

  Future<void> create() async {
    final story = await showModalBottomSheet<bool>(
      context: context,
      builder: (c) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.auto_awesome_outlined),
          title: const Text('Add to Status'), subtitle: const Text('Share for 24 hours'),
          onTap: () => Navigator.pop(c, true)),
        ListTile(leading: const Icon(Icons.add_photo_alternate_outlined),
          title: const Text(EchoWords.createEcho), subtitle: const Text('Share writing, pictures or video in the feed'),
          onTap: () => Navigator.pop(c, false)),
      ])),
    );
    if (story == null || !mounted) return;
    if (await composeCommunity(context, widget.api, story: story) && mounted) {
      setState(() => tab = story ? 'stories' : 'discover');
      await list.currentState?.reload();
    }
  }

  @override
  Widget build(BuildContext c) => Column(children: [
    Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Row(children: [
      FilledButton.icon(onPressed: create, icon: const Icon(Icons.add), label: const Text('Create')),
      const Spacer(),
      PopupMenuButton<String>(
        tooltip: 'Community options',
        onSelected: (v) => go(c, v == 'reports'
            ? MyReportsPage(api: widget.api) : MyInsightsPage(api: widget.api)),
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'insights', child: Text('My Insights')),
          PopupMenuItem(value: 'reports', child: Text('My reports')),
        ],
      ),
    ])),
    Padding(padding: const EdgeInsets.all(8), child: SegmentedButton<String>(
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(value: 'discover', label: Text('Feed')),
        ButtonSegment(value: 'following', label: Text('Following')),
        ButtonSegment(value: 'stories', label: Text('Status')),
      ],
      selected: {tab}, onSelectionChanged: (v) { updates.watch([]); setState(() => tab = v.first); },
    )),
    Expanded(child: PageList(
      key: list, api: widget.api, path: stories ? 'stories/' : 'social/posts/?feed=$tab',
      cacheOnPhone: !stories, publicCacheOnly: true,
      onItemsLoaded: (items) => updates.watch(stories ? [] : items),
      header: stories ? null : StatusStrip(api: widget.api, onAll: () => setState(() => tab = 'stories')),
      empty: stories ? 'No status updates yet' : EchoWords.emptyFeed,
      hint: stories ? 'Share a photo or a video with your contacts.' : 'Choose who can see your Echo when you create it.',
      tile: (p, reload) => PostCard(key: ValueKey(p['id']), api: widget.api,
        post: p, story: stories, reload: reload, videoContext: () {
          final page = list.currentState;
          return (posts: page?.items ?? [p], next: page?.next);
        }),
    )),
  ]);
}

enum _EchoShareAction { text, card, shareLink, copyLink, chat }

Future<void> shareCommunityPost(BuildContext context, SankofaApi api, Json post) async {
  final id = post['id'] as String;
  final canShareLink = post['audience'] != 'private';
  final canShareWriting = canShareWrittenEcho(api, post);
  final selected = await showModalBottomSheet<_EchoShareAction>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (c) => SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Text(EchoWords.shareEcho, style: Theme.of(c).textTheme.titleLarge)),
          if (canShareWriting) ...[
            ListTile(title: const Text('Share written text'), leading: const Icon(Icons.notes_rounded),
              onTap: () => Navigator.pop(c, _EchoShareAction.text)),
            ListTile(title: const Text('Share as Echo Card'), leading: const Icon(Icons.image_outlined),
              subtitle: const Text('Create an image from the original text'),
              onTap: () => Navigator.pop(c, _EchoShareAction.card)),
          ],
          if (canShareWriting && canShareLink) const Divider(height: 12),
          if (canShareLink) ...[
            ListTile(title: const Text('Share link'), leading: const Icon(Icons.link_rounded),
              onTap: () => Navigator.pop(c, _EchoShareAction.shareLink)),
            ListTile(title: const Text(EchoWords.copyEchoLink), leading: const Icon(Icons.copy_outlined),
              onTap: () => Navigator.pop(c, _EchoShareAction.copyLink)),
            ListTile(title: const Text('Send in chat'), leading: const Icon(Icons.chat_outlined),
              onTap: () => Navigator.pop(c, _EchoShareAction.chat)),
          ],
        ]),
      ),
    ),
  );
  if (!context.mounted || selected == null) return;
  final url = postLink(api, id);
  switch (selected) {
    case _EchoShareAction.card:
      await go(context, EchoCardPage(api: api, id: id, link: canShareLink ? url : null,
        openOriginal: (c) => go(c, PostDetailPage(api: api, id: id))));
      return;
    case _EchoShareAction.text:
      final result = await shareWrittenEcho(context, api, id);
      if (result == null || result.status == ShareResultStatus.dismissed) return;
    case _EchoShareAction.copyLink:
      await Clipboard.setData(ClipboardData(text: url));
      if (context.mounted) notice(context, 'Echo link copied.');
    case _EchoShareAction.chat:
      final contacts = await go<Set<String>>(context, ContactSelection(api: api));
      if (!context.mounted || contacts == null || contacts.isEmpty) return;
      final chat = obj(await api.request('messaging/conversations/', method: 'POST',
        data: {'user_id': contacts.first}));
      await api.request('messaging/conversations/${chat['id']}/messages/',
        method: 'POST', data: {'body': url});
      if (context.mounted) notice(context, 'Link sent. The original audience still applies.');
    case _EchoShareAction.shareLink:
      final result = await Share.share(url, sharePositionOrigin: echoShareOrigin(context));
      if (result.status == ShareResultStatus.dismissed) return;
  }
  if (canShareLink) unawaited(recordPostActivity(api, id, 'share'));
}

Future<void> recordStoryView(SankofaApi api, String id) async {
  try {
    await api.request('stories/$id/view/', method: 'POST', replayable: true);
  } catch (_) {
    // Opening a status remains possible if the view receipt is delayed.
  }
}

Future<void> replyToStory(BuildContext context, SankofaApi api, String id) async {
  final sent = await edit(context, title: 'Reply privately', action: 'Send reply',
    fields: const [Field('body', 'Message', max: 1000, lines: 4)],
    save: (data) async {
      await api.request('stories/$id/reply/', method: 'POST', data: data);
    },
  );
  if (sent && context.mounted) notice(context, 'Reply sent to your private chat.');
}

class PostCard extends StatefulWidget {
  const PostCard(
      {super.key,
      required this.api,
      required this.post,
      required this.story,
      required this.reload, this.detail = false, this.videoContext, this.videoPath});
  final SankofaApi api;
  final Json post;
  final bool story, detail;
  final VoidCallback reload;
  final ({List<Json> posts, String? next}) Function()? videoContext;
  final String? videoPath;
  @override
  State<PostCard> createState() => _PostState();
}

class _PostState extends State<PostCard> {
  bool busy = false;
  Json actionChanges = {};
  Json get p => {...widget.post, ...actionChanges};

  @override
  void didUpdateWidget(covariant PostCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.post, widget.post)) actionChanges = {};
  }
  String get id => p['id'] as String;
  String get path => '${widget.story ? 'stories' : 'social/posts'}/$id/';

  Future<void> act(String endpoint, bool remove) async {
    if (busy) return;
    setState(() => busy = true);
    await attempt(context, () async {
      final response = obj(await widget.api.request('$path$endpoint/', method: remove ? 'DELETE' : 'POST'));
      if (!mounted) return;
      final change = switch (endpoint) {
        'repost' => {'reposted_by_me': !remove, 'repost_count': response['count']},
        'like' => {'liked_by_me': !remove, 'like_count': response['count']},
        _ => {'reacted_by_me': !remove}
      };
      setState(() => actionChanges = {...actionChanges, ...change});
      if (widget.story || (endpoint == 'repost' && remove
          && obj(widget.post['reposted_by'])['user_id'] == widget.api.userId)) {
        widget.reload();
      }
    });
    if (mounted) setState(() => busy = false);
  }

  Future<void> openVideo() async {
    final feed = widget.videoContext?.call();
    final posts = feed?.posts ?? [p];
    final fallback = widget.story ? 'stories/?media=video' : 'social/posts/?media=video';
    await go(context, VideoFeedPage(
      api: widget.api,
      story: widget.story,
      onShare: (context, post) => shareCommunityPost(context, widget.api, post),
      onComments: (context, post) async {
        await go(context, CommentsPage(api: widget.api, post: post));
      },
      onStoryReply: (context, post) => replyToStory(context, widget.api, post['id'] as String),
      posts: posts.any((post) => post['id'] == id) ? List<Json>.of(posts) : [p, ...posts],
      startId: id,
      nextPage: feed == null ? (widget.videoPath ?? fallback) : feed.next,
      onWatched: widget.story ? null : (postId, seconds) {
        if (seconds > 0) unawaited(recordPostActivity(widget.api, postId, 'view', seconds: seconds));
      },
    ));
    if (mounted) widget.reload();
  }

  Future<void> openGallery(int index) async {
    final media = rows(p['media']);
    final pictures = media.where((item) => item['kind'] == 'photo').toList();
    if (pictures.isEmpty) return;
    final pic = media[index]['kind'] == 'photo' ? pictures.indexOf(media[index]) : 0;
    if (widget.story) {
      if (p['owner'] != widget.api.userId) unawaited(recordStoryView(widget.api, id));
    } else {
      unawaited(recordPostActivity(widget.api, id, 'view'));
    }
    await go(context, EchoGallery(api: widget.api, media: pictures, start: pic,
      cachePublic: !widget.story && p['audience'] == 'public'));
  }

  Future<void> openPost() async {
    await go(context, PostDetailPage(api: widget.api, id: id, story: widget.story, initial: widget.story ? widget.post : null));
    if (mounted) widget.reload();
  }

  @override
  Widget build(BuildContext c) {
    final p = this.p;
    final mine = (p['author'] ?? p['owner']) == widget.api.userId;
    final name = mine ? 'You' : personName(obj(p['creator']));
    final audiences = widget.story ? storyAudiences : feedAudiences;
    final reposter = obj(p['reposted_by']);
    final media = rows(p['media']);
    final canCard = !widget.story && canShareWrittenEcho(widget.api, p);
    final redistributor = reposter['user_id'] == widget.api.userId ? 'You' : personName(reposter);
    final label = media.isNotEmpty && media.every((item) => item['kind'] == 'video')
        ? 'video' : media.length == 1 && media.first['kind'] == 'photo' ? 'picture' : EchoWords.echo;
    final reEchoed = p['reposted_by_me'] == true;
    return Card(
        margin: const EdgeInsets.symmetric(vertical: 8),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (reposter.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8),
                child: Text('$redistributor ${EchoWords.reEchoed} this $label.',
                  style: Theme.of(c).textTheme.labelMedium)),
              Row(children: [
                PhotoAvatar(api: widget.api, person: obj(p['creator'])),
                const SizedBox(width: 12),
                Expanded(
                    child: InkWell(
                        onTap: mine
                            ? null
                            : () => go(
                                c,
                                PersonPage(
                                    api: widget.api,
                                    id: '${p['author'] ?? p['owner']}')),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(c).textTheme.titleMedium),
                              Text(
                                  '${audiences[p['audience']]} · ${dateLabel(widget.story ? p['expires_at'] : p['created_at'])}',
                                  style: Theme.of(c).textTheme.bodySmall)
                            ]))),
                PopupMenuButton<String>(
                    onSelected: (v) async {
                      if (v == 'edit') {
                        if (await composeCommunity(c, widget.api,
                            item: p, story: widget.story)) widget.reload();
                      }
                      if (v == 'delete' &&
                          await confirm(c, widget.story ? 'Delete status?' : EchoWords.deletePrompt,
                              'It will be removed for everyone.') &&
                          c.mounted)
                        await attempt(c, () async {
                          await widget.api.request(
                              '${widget.story ? 'stories' : 'social/posts'}/${p['id']}/',
                              method: 'DELETE');
                          widget.reload();
                        });
                      if (v == 'report' && c.mounted)
                        await report(c, widget.api, widget.story ? 'story' : 'post', p['id']);
                      if (v == 'insights' && c.mounted)
                        await go(c, PostInsightsPage(api: widget.api, id: id));
                      if (v == 'card' && c.mounted)
                        await go(c, EchoCardPage(api: widget.api, id: id,
                          link: p['audience'] == 'private' ? null : postLink(widget.api, id),
                          openOriginal: (context) => go(context, PostDetailPage(api: widget.api, id: id))));
                      if (v == 'original' && c.mounted) await openPost();
                    },
                    itemBuilder: (_) => [
                          if (mine)
                            PopupMenuItem(value: 'edit',
                              child: Text(widget.story ? 'Edit status' : EchoWords.editEcho)),
                          if (mine)
                            PopupMenuItem(value: 'delete',
                              child: Text(widget.story ? 'Delete status' : EchoWords.deleteEcho)),
                          if (canCard)
                            const PopupMenuItem(value: 'card', child: Text('Preview Echo Card')),
                          if (reposter.isNotEmpty)
                            const PopupMenuItem(value: 'original', child: Text(EchoWords.viewOriginal)),
                          if (mine && !widget.story)
                            const PopupMenuItem(value: 'insights', child: Text(EchoWords.echoAnalytics)),
                          if (!mine)
                            PopupMenuItem(value: 'report',
                              child: Text(widget.story ? 'Report status' : EchoWords.reportEcho))
                        ])
              ]),
            ])),
              if (media.isNotEmpty) CommunityMedia(
                api: widget.api, media: media,
                cachePublic: !widget.story && p['audience'] == 'public',
                onPhoto: openGallery, onVideo: openVideo,
              ),
              Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if ('${p['body'] ?? ''}'.isNotEmpty)
                Padding(padding: const EdgeInsets.symmetric(vertical: 12),
                  child: widget.detail
                      ? SelectableText('${p['body']}', style: Theme.of(c).textTheme.bodyLarge)
                      : InkWell(onTap: openPost, child: Text('${p['body']}', style: Theme.of(c).textTheme.bodyLarge))),
              if (widget.story && mine)
                TextButton.icon(
                  onPressed: () => go(c, StatusViewersPage(api: widget.api, id: id)),
                  icon: const Icon(Icons.visibility_outlined),
                  label: const Text('Viewers and likes'),
                ),
              if (widget.story && !mine)
                Wrap(children: [
                  if (!widget.detail)
                    TextButton(onPressed: openPost, child: const Text('Open status')),
                  TextButton.icon(onPressed: busy ? null : () => act('react', p['reacted_by_me'] == true),
                    icon: Icon(p['reacted_by_me'] == true ? Icons.favorite : Icons.favorite_border),
                    label: Text(p['reacted_by_me'] == true ? 'Liked' : 'Like')),
                  TextButton.icon(onPressed: () => replyToStory(c, widget.api, id), icon: const Icon(Icons.reply),
                    label: const Text('Reply privately')),
                ]),
              if (!widget.story) ...[
                const SizedBox(height: 10),
                Text('${countLabel(p['like_count'], 'Like', 'Likes')} · '
                  '${countLabel(p['comment_count'], 'Comment', 'Comments')} · '
                  '${countLabel(p['repost_count'], EchoWords.reEcho, EchoWords.reEchoes)}',
                  style: Theme.of(c).textTheme.labelMedium),
                Wrap(spacing: 4, children: [
                  TextButton.icon(onPressed: busy ? null : () => act('like', p['liked_by_me'] == true),
                    icon: Icon(p['liked_by_me'] == true ? Icons.favorite : Icons.favorite_border),
                    label: Text(p['liked_by_me'] == true ? 'Unlike' : 'Like')),
                  TextButton.icon(onPressed: () async {
                      unawaited(recordPostActivity(widget.api, id, 'view'));
                      await go(c, CommentsPage(api: widget.api, post: p));
                      if (mounted) {
                        setState(() => actionChanges = {});
                        widget.reload();
                      }
                    }, icon: const Icon(Icons.chat_bubble_outline), label: const Text('Comment')),
                  if (!mine && p['audience'] != 'private')
                    TextButton.icon(
                      style: reEchoed ? TextButton.styleFrom(
                        backgroundColor: Theme.of(c).colorScheme.secondaryContainer,
                        foregroundColor: AppColors.secondary) : null,
                      onPressed: busy ? null : () => act('repost', reEchoed),
                      icon: const Icon(Icons.repeat_rounded),
                      label: Text(reEchoed ? EchoWords.undoReEcho : EchoWords.reEcho)),
                  if (p['audience'] != 'private' || canCard)
                    TextButton.icon(onPressed: () => attempt(c, () => shareCommunityPost(c, widget.api, p)),
                      icon: const Icon(Icons.share_outlined), label: const Text('Share')),
                ]),
              ],
            ])),
        ]));
  }
}

class CommentsPage extends StatefulWidget {
  const CommentsPage({super.key, required this.api, required this.post});
  final SankofaApi api;
  final Json post;
  @override
  State<CommentsPage> createState() => _CommentsState();
}

class _CommentsState extends State<CommentsPage> {
  final list = GlobalKey<PageListState>();
  String get path => 'social/posts/${widget.post['id']}/comments/';
  @override
  Widget build(BuildContext c) => Frame(
      title: 'Comments',
      fab: FloatingActionButton.extended(
          onPressed: () async {
            if (await edit(c, title: 'Add a comment', fields: const [
              Field('body', 'Your comment', max: 1000, lines: 4)
            ], save: (d) async {
              await widget.api.request(path, method: 'POST', data: d);
            })) list.currentState?.reload();
          },
          icon: const Icon(Icons.add_comment_outlined),
          label: const Text('Comment')),
      child: PageList(
          key: list,
          api: widget.api,
          path: path,
          header: Note('${widget.post['body']}'),
          empty: 'Start the conversation',
          hint: 'Be the first to leave a comment.',
          tile: (p, reload) => Card(
              child: ListTile(
                  title: Text('${p['body']}'),
                  subtitle: Text(p['author'] == widget.api.userId
                      ? 'You'
                      : personName(obj(p['creator']))),
                  trailing: PopupMenuButton<String>(
                    onSelected: (value) async {
                      if (value == 'report') {
                        await report(c, widget.api, 'comment', p['id'] as String);
                      } else if (await confirm(c, 'Delete comment?', 'This comment will be removed.') && c.mounted) {
                        await attempt(c, () async {
                          await widget.api.request('$path${p['id']}/', method: 'DELETE');
                          reload();
                        });
                      }
                    },
                    itemBuilder: (_) => [
                      if (p['author'] != widget.api.userId)
                        const PopupMenuItem(value: 'report', child: Text('Report')),
                      if (p['author'] == widget.api.userId || widget.post['author'] == widget.api.userId)
                        const PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ],
                  )))));
}

class PostDetailPage extends StatefulWidget {
  const PostDetailPage({super.key, required this.api, required this.id, this.story = false, this.initial});
  final SankofaApi api;
  final String id;
  final bool story;
  final Json? initial;
  @override
  State<PostDetailPage> createState() => _PostDetailState();
}

class _PostDetailState extends State<PostDetailPage> {
  late Future<Json> data = fetch(initial: widget.initial);
  late final updates = EchoUpdates(widget.api, (_) {
    if (mounted) setState(() => data = fetch());
  });

  @override
  void dispose() {
    if (!widget.story) updates.dispose();
    super.dispose();
  }
  bool recorded = false;

  Future<Json> fetch({Json? initial}) async {
    final post = initial ?? obj(await widget.api.request('${widget.story ? 'stories' : 'social/posts'}/${widget.id}/'));
    if (widget.story && !recorded && post['owner'] != widget.api.userId) {
      recorded = true;
      unawaited(recordStoryView(widget.api, widget.id));
    }

    if (!widget.story && !recorded && rows(post['media']).every((file) => file['kind'] != 'video')) {
      recorded = true;
      unawaited(recordPostActivity(widget.api, widget.id, 'view'));
    }
    if (mounted && !widget.story) updates.watch([post]);
    return post;
  }

  @override
  Widget build(BuildContext context) => Frame(
    title: widget.story ? 'Status' : EchoWords.echoDetails,
    child: FutureBuilder<Json>(future: data, builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (!snapshot.hasData) return Center(
        child: TextButton(onPressed: () => setState(() => data = fetch()),
          child: Text(widget.story ? 'Status unavailable · Try again' : '${EchoWords.unavailable} · Try again')),
      );
      return ListView(padding: const EdgeInsets.all(16), children: [
        PostCard(api: widget.api, post: snapshot.data!, story: widget.story, detail: true,
          reload: () => setState(() => data = fetch())),
      ]);
    }),
  );
}

class StatusViewersPage extends StatelessWidget {
  const StatusViewersPage({super.key, required this.api, required this.id});
  final SankofaApi api;
  final String id;

  @override
  Widget build(BuildContext context) => Frame(
    title: 'Viewers and likes',
    child: PageList(
      api: api, path: 'stories/$id/viewers/',
      empty: 'No views yet', hint: 'People who open or like this status will appear here.',
      tile: (item, _) {
        final person = obj(item['person']);
        final liked = item['liked'] == true;
        return ListTile(
          leading: PhotoAvatar(api: api, person: person),
          title: Text(personName(person)),
          subtitle: Text(dateLabel(item['viewed_at'])),
          trailing: Icon(liked ? Icons.favorite : Icons.visibility_outlined,
            semanticLabel: liked ? 'Liked this status' : 'Viewed this status'),
        );
      },
    ),
  );
}

class ProfilePostsPage extends StatelessWidget {
  const ProfilePostsPage({super.key, required this.api, required this.userId});
  final SankofaApi api;
  final String userId;
  @override
  Widget build(BuildContext context) => Frame(
    title: '${EchoWords.echoes} and ${EchoWords.reEchoes}',
    child: PageList(api: api, path: 'social/posts/?profile=$userId',
      empty: EchoWords.emptyProfile, hint: 'Only Echoes you can see appear here.',
      tile: (p, reload) => PostCard(key: ValueKey(p['id']), api: api,
        post: p, story: false, reload: reload, videoPath: 'social/posts/?profile=$userId&media=video')),
  );
}

class MyReportsPage extends StatelessWidget {
  const MyReportsPage({super.key, required this.api});
  final SankofaApi api;
  @override
  Widget build(BuildContext context) => Frame(
    title: 'My reports',
    child: PageList(api: api, path: 'moderation/reports/',
      empty: 'No reports', hint: 'Reports you submit and their status appear here.',
      tile: (r, _) => ListTile(
        title: Text('${reportCategories[r['category']] ?? 'Report'} · ${r['target_type'] == 'post' ? EchoWords.echo : r['target_type']}'),
        subtitle: Text(dateLabel(r['created_at'])),
        trailing: Text(switch (r['status']) {
          'resolved' => 'Reviewed', 'reviewing' => 'In review', _ => 'Submitted',
        }),
      )),
  );
}

class MyInsightsPage extends StatelessWidget {
  const MyInsightsPage({super.key, required this.api});
  final SankofaApi api;
  @override
  Widget build(BuildContext context) => Frame(
    title: 'My Insights',
    child: PageList(api: api, path: 'social/posts/?feed=mine',
      empty: EchoWords.emptyProfile, hint: 'Performance for your Echoes and videos appears here.',
      tile: (p, _) => ListTile(
        title: Text('${p['body']}'.trim().isEmpty ? 'Media Echo' : '${p['body']}',
          maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(dateLabel(p['created_at'])),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => go(context, PostInsightsPage(api: api, id: p['id'] as String)),
      )),
  );
}

class PostInsightsPage extends StatefulWidget {
  const PostInsightsPage({super.key, required this.api, required this.id});
  final SankofaApi api;
  final String id;
  @override
  State<PostInsightsPage> createState() => _InsightsState();
}

class _InsightsState extends State<PostInsightsPage> {
  late Future<Json> result = load();

  Future<Json> load() async => obj(await widget.api.request('social/posts/${widget.id}/insights/'));

  @override
  Widget build(BuildContext context) => Frame(title: EchoWords.echoAnalytics,
    child: FutureBuilder<Json>(future: result, builder: (c, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (!snapshot.hasData) return Center(
        child: TextButton(onPressed: () => setState(() => result = load()),
          child: const Text('Unable to load insights · Try again')),
      );
      final values = snapshot.data!;
      final metrics = {
        'Echo Views': '${values['views']}',
        'Unique viewers': '${values['unique_viewers']}',
        if ((values['video_plays'] as num? ?? 0) > 0) ...{
          'Watch time': '${values['watch_seconds']} s',
          'Completion rate': '${values['completion_rate']}%',
        },
        'Likes': '${values['likes']}', 'Comments': '${values['comments']}',
        'Shares': '${values['shares']}', EchoWords.reEchoes: '${values['reposts']}',
      };
      return ListView(padding: const EdgeInsets.all(16), children: [
        const Note('Views, watch time and shares cover the last 30 days. Repeat views and shares by the same person count once per day.'),
        for (final m in metrics.entries) ListTile(title: Text(m.key), trailing: Text(m.value)),
      ]);
    }),
  );
}

class StatusStrip extends StatefulWidget {
  const StatusStrip({super.key, required this.api, required this.onAll});
  final SankofaApi api;
  final VoidCallback onAll;
  @override
  State<StatusStrip> createState() => _StatusStripState();
}

class _StatusStripState extends State<StatusStrip> {
  late Future<List<Json>> statuses = load();
  Future<List<Json>> load() async => rows(await widget.api.request('stories/'));

  @override
  Widget build(BuildContext c) => FutureBuilder<List<Json>>(
    future: statuses,
    builder: (c, data) {
      final items = data.data ?? [];
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextButton(onPressed: widget.onAll, child: const Text('View status updates')),
        if (items.isNotEmpty)
          SizedBox(
            height: 76,
            child: ListView.separated(
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              scrollDirection: Axis.horizontal,
              itemCount: items.length,
              itemBuilder: (c, index) {
                final item = items[index];
                final name = item['owner'] == widget.api.userId ? 'You' : personName(obj(item['creator']));
                return SizedBox(width: 70, child: InkWell(
                  onTap: () async {
                    await go(c, PostDetailPage(api: widget.api, id: item['id'] as String, story: true, initial: item));
                    if (mounted) setState(() => statuses = load());
                  },
                  child: Column(children: [
                    Avatar(name),
                    Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ]),
                ));
              },
            ),
          ),
      ]);
    },
  );
}
