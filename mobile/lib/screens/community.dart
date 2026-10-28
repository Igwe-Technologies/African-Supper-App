import 'package:flutter/material.dart';
import '../api.dart';
import '../ui.dart';
import 'people.dart';

const audiences = {
  'private': 'Only me',
  'contacts': 'My contacts',
  'public': 'Everyone'
};
Future<bool> compose(BuildContext c, SankofaApi api,
        {Json? item, bool story = false}) =>
    edit(c,
        title: item == null
            ? (story ? 'Share a story' : 'Create a post')
            : 'Edit ${story ? 'story' : 'post'}',
        description: story
            ? 'Text stories expire after 24 hours.'
            : 'Choose who can see your post before sharing.',
        fields: [
          Field('body', 'What would you like to share?',
              max: story ? 1000 : 4000,
              lines: 6,
              initial: '${item?['body'] ?? ''}'),
          Field('audience', 'Who can see this?',
              initial: '${item?['audience'] ?? 'private'}',
              options: story
                  ? {'private': 'Only me', 'contacts': 'My contacts'}
                  : audiences)
        ], save: (d) async {
      await api.request(
          '${story ? 'stories' : 'social/posts'}/${item == null ? '' : '${item['id']}/'}',
          method: item == null ? 'POST' : 'PATCH',
          data: d);
    });
Future<void> report(
    BuildContext c, SankofaApi api, String type, String id) async {
  await edit(c,
      title: 'Report content',
      action: 'Send report',
      description:
          'Explain what happened. Your report is visible to the moderation team.',
      fields: const [
        Field('reason', 'Reason', max: 1000, lines: 5)
      ], save: (d) async {
    await api.request('moderation/reports/',
        method: 'POST', data: {...d, 'target_type': type, 'target_id': id});
  });
}

class CommunityPage extends StatefulWidget {
  const CommunityPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<CommunityPage> createState() => _CommunityState();
}

class _CommunityState extends State<CommunityPage> {
  bool stories = false;
  final list = GlobalKey<PageListState>();
  @override
  Widget build(BuildContext c) => Column(children: [
        Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Expanded(
                  child: SegmentedButton<bool>(segments: const [
                ButtonSegment(value: false, label: Text('Feed')),
                ButtonSegment(value: true, label: Text('Stories'))
              ], selected: {
                stories
              }, onSelectionChanged: (v) => setState(() => stories = v.first))),
              const SizedBox(width: 12),
              IconButton.filled(
                  tooltip: stories ? 'Create story' : 'Create post',
                  onPressed: () async {
                    if (await compose(c, widget.api, story: stories))
                      list.currentState?.reload();
                  },
                  icon: const Icon(Icons.add))
            ])),
        Expanded(
            child: PageList(
                key: list,
                api: widget.api,
                path: stories ? 'stories/' : 'social/posts/',
                empty: stories
                    ? 'A moment worth sharing'
                    : 'Your community starts here',
                hint: stories
                    ? 'Share a text story with your contacts.'
                    : 'Create a post and choose your audience.',
                tile: (p, reload) => PostCard(
                    api: widget.api, post: p, story: stories, reload: reload)))
      ]);
}

class PostCard extends StatefulWidget {
  const PostCard(
      {super.key,
      required this.api,
      required this.post,
      required this.story,
      required this.reload});
  final SankofaApi api;
  final Json post;
  final bool story;
  final VoidCallback reload;
  @override
  State<PostCard> createState() => _PostState();
}

class _PostState extends State<PostCard> {
  bool busy = false;
  @override
  Widget build(BuildContext c) {
    final p = widget.post;
    final mine = (p['author'] ?? p['owner']) == widget.api.userId;
    final name = mine ? 'You' : personName(obj(p['creator']));
    return Card(
        margin: const EdgeInsets.symmetric(vertical: 8),
        child: Padding(
            padding: const EdgeInsets.all(18),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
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
                        if (await compose(c, widget.api,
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
                        await report(c, widget.api, 'post', p['id']);
                    },
                    itemBuilder: (_) => [
                          if (mine)
                            const PopupMenuItem(
                                value: 'edit', child: Text('Edit')),
                          if (mine)
                            const PopupMenuItem(
                                value: 'delete', child: Text('Delete')),
                          if (!mine && !widget.story)
                            const PopupMenuItem(
                                value: 'report', child: Text('Report'))
                        ])
              ]),
              const SizedBox(height: 18),
              SelectableText('${p['body']}',
                  style: TextStyle(
                      fontSize: widget.story ? 23 : 16,
                      height: 1.5,
                      color: AppColors.textPrimary)),
              const SizedBox(height: 16),
              if (widget.story)
                const Text('Story · expires at the time shown',
                    style: TextStyle(fontSize: 11))
              else
                Wrap(spacing: 12, children: [
                  TextButton.icon(
                      onPressed: busy
                          ? null
                          : () async {
                              setState(() => busy = true);
                              await attempt(c, () async {
                                await widget.api.request(
                                    'social/posts/${p['id']}/like/',
                                    method: p['liked_by_me'] == true
                                        ? 'DELETE'
                                        : 'POST');
                                widget.reload();
                              });
                              if (mounted) setState(() => busy = false);
                            },
                      icon: Icon(p['liked_by_me'] == true
                          ? Icons.favorite
                          : Icons.favorite_border),
                      label: Text('${p['like_count'] ?? 0}')),
                  TextButton.icon(
                      onPressed: () =>
                          go(c, CommentsPage(api: widget.api, post: p)),
                      icon: const Icon(Icons.chat_bubble_outline),
                      label: Text('Comments ${p['comment_count'] ?? ''}'))
                ])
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
                  trailing: p['author'] == widget.api.userId ||
                          widget.post['author'] == widget.api.userId
                      ? IconButton(
                          tooltip: 'Delete comment',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () async {
                            if (await confirm(c, 'Delete comment?',
                                    'This comment will be removed.') &&
                                c.mounted)
                              await attempt(c, () async {
                                await widget.api.request('$path${p['id']}/',
                                    method: 'DELETE');
                                reload();
                              });
                          })
                      : null))));
}
