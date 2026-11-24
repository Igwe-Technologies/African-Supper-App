import 'dart:async';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../community/video_feed.dart';
import '../community/composer.dart';
import '../api.dart';
import '../ui.dart';
import 'chat.dart' show PrivateImage;
import 'people.dart';

const reportCategories = {
  'spam': 'Spam', 'harassment': 'Harassment', 'scam': 'Scam or impersonation',
  'unsafe': 'Unsafe content', 'privacy': 'Privacy violation', 'other': 'Other',
};

Future<void> report(BuildContext c, SankofaApi api, String type, String id) async {
  final sent = await edit(c,
    title: 'Report ${type == 'user' ? 'account' : type}',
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

String postLink(SankofaApi api, String id) => '${api.resolve('').origin}/community/posts/$id/';

String? sharedPostId(Uri uri, SankofaApi api) {
  final parts = uri.pathSegments.where((p) => p.isNotEmpty).toList();
  final pattern = RegExp(r'^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$');
  if (uri.scheme == 'sankofa' && uri.host == 'post' && parts.length == 1 &&
      pattern.hasMatch(parts.first)) return parts.first;
  if ((uri.scheme == 'https' || uri.scheme == 'http') && parts.length == 3 &&
      parts[0] == 'community' && parts[1] == 'posts' &&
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

  Future<void> create() async {
    final story = await showModalBottomSheet<bool>(
      context: context,
      builder: (c) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.auto_awesome_outlined),
          title: const Text('Add to Status'), subtitle: const Text('Share for 24 hours'),
          onTap: () => Navigator.pop(c, true)),
        ListTile(leading: const Icon(Icons.add_photo_alternate_outlined),
          title: const Text('Create a Post'), subtitle: const Text('Share photos or a video in the feed'),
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
      selected: {tab}, onSelectionChanged: (v) => setState(() => tab = v.first),
    )),
    Expanded(child: PageList(
      key: list, api: widget.api, path: stories ? 'stories/' : 'social/posts/?feed=$tab',
      header: stories ? null : StatusStrip(api: widget.api, onAll: () => setState(() => tab = 'stories')),
      empty: stories ? 'No status updates yet' : 'No posts here yet',
      hint: stories ? 'Share a photo or a video with your contacts.' : 'Create a post and choose its audience.',
      tile: (p, reload) => PostCard(key: ValueKey(p['id']), api: widget.api,
        post: p, story: stories, reload: reload, videoContext: () {
          final page = list.currentState;
          return (posts: page?.items ?? [p], next: page?.next);
        }),
    )),
  ]);
}

Future<void> shareCommunityPost(BuildContext context, SankofaApi api, String id) async {
  final selected = await showModalBottomSheet<String>(
    context: context,
    builder: (c) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
      ListTile(title: const Text('Share a link'), leading: const Icon(Icons.link),
        onTap: () => Navigator.pop(c, 'link')),
      ListTile(title: const Text('Send in chat'), leading: const Icon(Icons.chat_outlined),
        onTap: () => Navigator.pop(c, 'chat')),
    ])),
  );
  if (!context.mounted || selected == null) return;
  final url = postLink(api, id);
  if (selected == 'chat') {
    final contacts = await go<Set<String>>(context, ContactSelection(api: api));
    if (!context.mounted || contacts == null || contacts.isEmpty) return;
    final chat = obj(await api.request('messaging/conversations/', method: 'POST',
      data: {'user_id': contacts.first}));
    await api.request('messaging/conversations/${chat['id']}/messages/',
      method: 'POST', data: {'body': url});
    if (context.mounted) notice(context, 'Link sent. The original audience still applies.');
  } else {
    final box = context.findRenderObject() as RenderBox?;
    final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    final result = await Share.share(url, sharePositionOrigin: origin);
    if (result.status == ShareResultStatus.dismissed) return;
  }
  unawaited(recordPostActivity(api, id, 'share'));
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
  Json get p => widget.post;
  String get id => p['id'] as String;
  String get path => '${widget.story ? 'stories' : 'social/posts'}/$id/';

  Future<void> act(String endpoint, bool remove) async {
    if (busy) return;
    setState(() => busy = true);
    await attempt(context, () async {
      await widget.api.request('$path$endpoint/', method: remove ? 'DELETE' : 'POST');
      widget.reload();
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
      onShare: (context, post) => shareCommunityPost(context, widget.api, post['id'] as String),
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

  Future<void> openPost() async {
    await go(context, PostDetailPage(api: widget.api, id: id, story: widget.story, initial: widget.story ? widget.post : null));
    if (mounted) widget.reload();
  }

  @override
  Widget build(BuildContext c) {
    final p = widget.post;
    final mine = (p['author'] ?? p['owner']) == widget.api.userId;
    final name = mine ? 'You' : personName(obj(p['creator']));
    final audiences = widget.story ? storyAudiences : feedAudiences;
    final reposter = obj(p['reposted_by']);
    final media = rows(p['media']);
    return Card(
        margin: const EdgeInsets.symmetric(vertical: 8),
        child: Padding(
            padding: const EdgeInsets.all(18),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (reposter.isNotEmpty) Text('${personName(reposter)} reposted',
                style: Theme.of(c).textTheme.labelMedium),
              Row(children: [
                Avatar(name),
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
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold)),
                              Text(
                                  '${audiences[p['audience']]} · ${dateLabel(widget.story ? p['expires_at'] : p['created_at'])}',
                                  style: const TextStyle(
                                      fontSize: 11, color: Colors.black54))
                            ]))),
                PopupMenuButton<String>(
                    onSelected: (v) async {
                      if (v == 'edit') {
                        if (await composeCommunity(c, widget.api,
                            item: p, story: widget.story)) widget.reload();
                      }
                      if (v == 'delete' &&
                          await confirm(c, 'Delete this item?',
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
                    },
                    itemBuilder: (_) => [
                          if (mine)
                            const PopupMenuItem(
                                value: 'edit', child: Text('Edit')),
                          if (mine)
                            const PopupMenuItem(
                                value: 'delete', child: Text('Delete')),
                          if (mine && !widget.story)
                            const PopupMenuItem(value: 'insights', child: Text('Insights')),
                          if (!mine)
                            const PopupMenuItem(
                                value: 'report', child: Text('Report'))
                        ])
              ]),
              if (media.isNotEmpty) CommunityMedia(
                api: widget.api, media: media,
                onPhoto: widget.detail ? null : openPost,
                onVideo: openVideo,
              ),
              if ('${p['body'] ?? ''}'.isNotEmpty)
                Padding(padding: const EdgeInsets.symmetric(vertical: 12),
                  child: widget.detail
                      ? SelectableText('${p['body']}')
                      : InkWell(onTap: openPost, child: Text('${p['body']}'))),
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
              if (!widget.story)
                Wrap(spacing: 5, children: [
                  TextButton.icon(onPressed: busy ? null : () => act('like', p['liked_by_me'] == true),
                    icon: Icon(p['liked_by_me'] == true ? Icons.favorite : Icons.favorite_border),
                    label: Text('${p['like_count'] ?? 0}')),
                  TextButton.icon(onPressed: () async {
                      unawaited(recordPostActivity(widget.api, id, 'view'));
                      await go(c, CommentsPage(api: widget.api, post: p));
                      if (mounted) widget.reload();
                    }, icon: const Icon(Icons.chat_bubble_outline),
                    label: Text('${p['comment_count'] ?? 0}')),
                  if (p['audience'] != 'private')
                    TextButton.icon(onPressed: () => attempt(c, () => shareCommunityPost(c, widget.api, id)), icon: const Icon(Icons.ios_share), label: const Text('Share')),
                  if (!mine && p['audience'] != 'private')
                    TextButton.icon(onPressed: busy ? null : () => act('repost', p['reposted_by_me'] == true),
                      icon: const Icon(Icons.repeat),
                      label: Text(p['reposted_by_me'] == true ? 'Reposted' : 'Repost')),
                ]),
            ])));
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

class CommunityMedia extends StatefulWidget {
  const CommunityMedia({super.key, required this.api, required this.media, this.onPhoto, this.onVideo});
  final SankofaApi api;
  final List<Json> media;
  final VoidCallback? onPhoto;
  final VoidCallback? onVideo;
  @override
  State<CommunityMedia> createState() => _CommunityMediaState();
}

class _CommunityMediaState extends State<CommunityMedia> {
  int page = 0;

  @override
  Widget build(BuildContext context) {
    final video = widget.media.first['kind'] == 'video' ? widget.media.first : null;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          height: 242,
          child: video != null
              ? Stack(fit: StackFit.expand, children: [
                  if (video['cover_path'] != null)
                    PrivateImage(api: widget.api, url: video['cover_path'] as String),
                  Center(child: FilledButton.icon(
                    onPressed: widget.onVideo,
                    icon: const Icon(Icons.play_arrow), label: const Text('Play video'),
                  )),
                ])
              : Stack(children: [
                  PageView.builder(
                    itemCount: widget.media.length,
                    onPageChanged: (index) => setState(() => page = index),
                    itemBuilder: (context, i) => InkWell(
                      onTap: widget.onPhoto,
                      child: PrivateImage(api: widget.api, url: widget.media[i]['path'] as String),
                    ),
                  ),
                  if (widget.media.length > 1)
                    Positioned(right: 10, bottom: 10,
                      child: Chip(label: Text('${page + 1} / ${widget.media.length}'))),
                ]),
        ),
      ),
    );
  }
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
    return post;
  }

  @override
  Widget build(BuildContext context) => Frame(
    title: widget.story ? 'Status' : 'Post',
    child: FutureBuilder<Json>(future: data, builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (!snapshot.hasData) return Center(
        child: TextButton(onPressed: () => setState(() => data = fetch()),
          child: const Text('Post unavailable · Try again')),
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
    title: 'Posts and reposts',
    child: PageList(api: api, path: 'social/posts/?profile=$userId',
      empty: 'No posts available', hint: 'Only posts you can see appear here.',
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
        title: Text('${reportCategories[r['category']] ?? 'Report'} · ${r['target_type']}'),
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
      empty: 'No posts yet', hint: 'Your individual post and video performance appears here.',
      tile: (p, _) => ListTile(
        title: Text('${p['body']}'.trim().isEmpty ? 'Media post' : '${p['body']}',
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
  Widget build(BuildContext context) => Frame(title: 'Post insights',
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
        'Views': '${values['views']}',
        'Unique viewers': '${values['unique_viewers']}',
        if ((values['video_plays'] as num? ?? 0) > 0) ...{
          'Watch time': '${values['watch_seconds']} s',
          'Completion rate': '${values['completion_rate']}%',
        },
        'Likes': '${values['likes']}', 'Comments': '${values['comments']}',
        'Shares': '${values['shares']}', 'Reposts': '${values['reposts']}',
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
