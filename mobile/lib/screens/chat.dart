import 'dart:async';
import 'dart:convert';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:uuid/uuid.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';
import 'package:mime/mime.dart';
import 'package:share_plus/share_plus.dart';
import '../api.dart';
import '../ui.dart';
import 'people.dart';
import 'community.dart' show PostDetailPage, report, sharedPostId;
import 'organizer.dart';
import 'voice.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';

class ChatsPage extends StatefulWidget {
  const ChatsPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<ChatsPage> createState() => _ChatsState();
}

class _ChatsState extends State<ChatsPage> with WidgetsBindingObserver {
  Timer? timer;
  bool active = true;
  bool syncing = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    timer = Timer.periodic(const Duration(seconds: 10), (_) => sync());
  }
  Future<void> sync() async {
    if (!mounted || !active || syncing || !widget.api.signedIn ||
        !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    syncing = true;
    try { await list.currentState?.reload(preserveHistory: true); }
    finally { syncing = false; }
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    active = state == AppLifecycleState.resumed;
    if (active) sync();
  }
  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  Future<void> chatOptions(Json conversation, Json person) async {
    final id = conversation['id'] as String;
    final option = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.add_alarm), title: const Text('Set a reminder'),
          onTap: () => Navigator.pop(context, 'reminder')),
        ListTile(leading: const Icon(Icons.delete_outline), title: const Text('Delete chat'),
          onTap: () => Navigator.pop(context, 'delete')),
      ])),
    );
    if (!mounted) return;
    if (option == 'reminder') {
      await remindAbout(context, widget.api, 'chat', id);
    } else if (option == 'delete' && await confirm(context, 'Delete chat with ${personName(person)}?',
        'This clears the chat from your account. The other person keeps their copy.')) {
      if (!mounted) return;
      await attempt(context, () async {
        await widget.api.request('messaging/conversations/$id/', method: 'DELETE');
        await list.currentState?.reload();
      });
    }
  }

  final list = GlobalKey<PageListState>();
  @override
  Widget build(BuildContext c) => Stack(children: [
        PageList(
            key: list,
            api: widget.api,
            path: 'messaging/conversations/',
            empty: 'Say hello',
            hint: 'Start a conversation with someone you know.',
            tile: (p, reload) {
              final person = obj(p['other_participant']),
                  last = obj(p['last_message']);
              return Card(
                  child: ListTile(
                      onLongPress: () => chatOptions(p, person),
                      contentPadding: const EdgeInsets.all(16),
                      leading: PhotoAvatar(key: ValueKey(person['user_id']), api: widget.api, person: person),
                      title: Text(personName(person),
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text(
                          last['is_deleted'] == true
                              ? 'Message deleted'
                              : '${last['body'] ?? ''}'.isNotEmpty
                                  ? '${last['body']}'
                                  : last['attachment'] != null
                                      ? 'Attachment'
                                      : 'Start a conversation',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                      trailing: (p['unread_count'] ?? 0) > 0
                          ? Badge(label: Text('${p['unread_count']}'))
                          : null,
                      onTap: () async {
                        await go(
                            c,
                            ChatPage(
                                api: widget.api,
                                id: p['id'],
                                title: personName(person),
                                person: person));
                        reload();
                      }));
            }),
        Positioned(
            right: 20,
            bottom: 20,
            child: FloatingActionButton.extended(
                onPressed: () async {
                  await go(c, PeoplePage(api: widget.api));
                  list.currentState?.reload();
                },
                icon: const Icon(Icons.edit_outlined),
                label: const Text('New chat')))
      ]);
}

class ChatPage extends StatefulWidget {
  const ChatPage(
      {super.key,
      required this.api,
      required this.id,
      required this.title,
      this.group = false,
      this.person});
  final SankofaApi api;
  final String id, title;
  final bool group;
  final Json? person;
  @override
  State<ChatPage> createState() => _ChatState();
}

class _ChatState extends State<ChatPage> with WidgetsBindingObserver {
  final text = TextEditingController();
  final list = GlobalKey<PageListState>();
  Timer? timer;
  bool sending = false, refreshing = false, foreground = true;
  Uint8List? pendingVoice;
  String? pendingVoiceId, groupTextId, groupTextBody;
  Json? reply;
  late Json chatPerson = widget.person ?? {};
  Json? peerPresence;
  final submittedReadIds = <String>{};
  bool sendingReceipts = false;

  bool get isActiveChat => mounted && foreground && widget.api.signedIn &&
      (ModalRoute.of(context)?.isCurrent ?? false);

  void queueReceipts() {
    if (widget.group || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(markVisibleRead()));
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> markVisibleRead() async {
    if (widget.group || !isActiveChat || sendingReceipts) return;
    final items = list.currentState?.items ?? [];
    final ids = items.where((item) => item['is_mine'] == false && item['is_deleted'] != true)
        .map((item) => item['id']).whereType<String>()
        .where((id) => !submittedReadIds.contains(id)).take(100).toList();
    if (ids.isEmpty) return;
    sendingReceipts = true;
    try {
      await widget.api.request('messaging/conversations/${widget.id}/read/',
          method: 'POST', data: {'message_ids': ids});
      submittedReadIds.addAll(ids);
      queueReceipts();
    } catch (_) {
      // Keep the IDs eligible for retry on the next successful refresh.
    } finally {
      sendingReceipts = false;
    }
  }

  Future<void> loadPeer() async {
    if (widget.group || !isActiveChat) return;
    try {
      if (chatPerson['user_id'] == null) {
        final conversation = obj(await widget.api.request('messaging/conversations/${widget.id}/'));
        if (!mounted) return;
        setState(() => chatPerson = obj(conversation['other_participant']));
      }
      final id = chatPerson['user_id'];
      if (id == null) return;
      final profile = obj(await widget.api.request('profiles/$id/'));
      if (mounted) setState(() => peerPresence = profile);
    } catch (_) {
      if (mounted) setState(() => peerPresence = {});
    }
  }

  WebSocketChannel? socket;
  StreamSubscription<dynamic>? socketSubscription;
  bool connecting = false, connected = false, peerTyping = false;
  Timer? typingExpiry;
  DateTime lastTyping = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> connectSocket() async {
    if (widget.group ||
        !foreground ||
        connecting ||
        socket != null ||
        !widget.api.signedIn) return;
    connecting = true;
    try {
      final uri = await widget.api.messagingSocket();
      if (!mounted || !foreground) return;
      final channel = WebSocketChannel.connect(uri);
      socket = channel;
      socketSubscription = channel.stream.listen((raw) {
        if (!mounted || !foreground) return;
        try {
          final event = obj(jsonDecode(raw as String));
          final payload = obj(event['payload']);
          if (event['type'] == 'chat.joined') {
            setState(() => connected = true);
          } else if (event['type'] == 'chat.typing' &&
              payload['user_id'] != widget.api.userId) {
            setState(() => peerTyping = payload['is_typing'] == true);
            typingExpiry?.cancel();
            typingExpiry = Timer(const Duration(seconds: 5), () {
              if (mounted) setState(() => peerTyping = false);
            });
          } else {
            list.currentState?.messageEvent('${event['type']}', payload);
            if (event['type'] == 'chat.message' && isActiveChat) queueReceipts();
          }
        } catch (_) {
          /* Ignore malformed frames without logging private data. */
        }
      }, onError: (_) => closeSocket(), onDone: closeSocket);
      await channel.ready.timeout(const Duration(seconds: 10));
      if (socket == channel && mounted && foreground)
        channel.sink.add(jsonEncode(
            {'action': 'join_conversation', 'conversation_id': widget.id}));
    } catch (_) {
      closeSocket();
    } finally {
      connecting = false;
    }
  }

  void closeSocket() {
    final old = socket;
    socket = null;
    socketSubscription?.cancel();
    socketSubscription = null;
    old?.sink.close();
    if (mounted && connected)
      setState(() {
        connected = false;
        peerTyping = false;
      });
  }

  void typing(String value) {
    if (!connected || DateTime.now().difference(lastTyping).inSeconds < 3)
      return;
    lastTyping = DateTime.now();
    socket?.sink.add(jsonEncode({
      'action': 'typing',
      'conversation_id': widget.id,
      'is_typing': value.isNotEmpty
    }));
  }

  String get messageListPath => widget.group ? '$path?chronological=true' : path;

  String get path => widget.group
      ? 'groups/${widget.id}/messages/'
      : 'messaging/conversations/${widget.id}/messages/';
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    connectSocket();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(loadPeer()));
    timer = Timer.periodic(const Duration(seconds: 10), (tick) {
      if (!connected || tick.tick % 3 == 0) refresh();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    typingExpiry?.cancel();
    connected = false;
    closeSocket();
    WidgetsBinding.instance.removeObserver(this);
    text.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground) {
      connectSocket();
      refresh();
    } else {
      closeSocket();
    }
  }

  Future<void> refresh() async {
    if (foreground && mounted && (ModalRoute.of(context)?.isCurrent ?? false))
      connectSocket();
    if (refreshing ||
        !foreground ||
        !mounted ||
        !(ModalRoute.of(context)?.isCurrent ?? false) ||
        !widget.api.signedIn) return;
    refreshing = true;
    try {
      await list.currentState?.reload(preserveHistory: true);
      if (!widget.group) await loadPeer();
    } finally {
      refreshing = false;
    }
  }

  Future<void> send() async {
    if (sending || text.text.trim().isEmpty) return;
    setState(() => sending = true);
    try {
      final body = text.text.trim();
      if (widget.group && body != groupTextBody) {
        groupTextId = const Uuid().v4();
        groupTextBody = body;
      }
      await widget.api.request(path, method: 'POST', data: {
        'body': body,
        if (widget.group) 'client_id': groupTextId,
        if (reply != null && !widget.group) 'reply_to': reply!['id']
      });
      if (!mounted) return;
      text.clear();
      groupTextId = groupTextBody = null;
      setState(() => reply = null);
      await list.currentState?.reload(preserveHistory: true);
    } catch (e) {
      if (mounted) notice(context, e);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> voice() async {
    if (sending || pendingVoice != null) return;
    final bytes = await go<Uint8List>(context, const VoiceRecorderPage());
    if (bytes == null || !mounted) return;
    setState(() {
      pendingVoice = bytes;
      pendingVoiceId = const Uuid().v4();
    });
    await sendVoice();
  }

  Future<void> sendVoice() async {
    final bytes = pendingVoice;
    if (sending || bytes == null) return;
    setState(() => sending = true);
    try {
      await widget.api.upload('${path}attachment/', bytes, 'voice-message.wav',
          'audio/wav', responseTimeout: const Duration(seconds: 85), fields: {
        'message_type': 'voice_note',
        if (widget.group) 'client_id': pendingVoiceId,
      });
      if (!mounted) return;
      setState(() {
        pendingVoice = null;
        pendingVoiceId = null;
      });
      await list.currentState?.reload(preserveHistory: true);
    } catch (e) {
      if (mounted) notice(context, e);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }
  Future<void> emoji() async {
    final chosen = await showModalBottomSheet<String>(context: context, builder: (c) => SafeArea(child: Padding(padding: const EdgeInsets.all(20), child: Wrap(spacing: 10, children: [
      for (final e in ['😀','😂','😍','🥰','😊','😢','🙏','👍','❤️','🎉','🔥','💪','👏','✅','🇸🇱','🌍'])
        TextButton(onPressed: () => Navigator.pop(c, e), child: Text(e, style: const TextStyle(fontSize: 28)))
    ]))));
    if (chosen != null && mounted) {
      final selection = text.selection;
      final start = selection.isValid ? selection.start : text.text.length;
      final end = selection.isValid ? selection.end : text.text.length;
      text.value = TextEditingValue(text: text.text.replaceRange(start, end, chosen), selection: TextSelection.collapsed(offset: start + chosen.length));
    }
  }

  Future<void> attach() async {
    final kind = await showModalBottomSheet<String>(
        context: context,
        builder: (c) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final e in {
                'image': 'Photo · 8 MB',
                'video': 'Video · 50 MB',
                'document': 'Document · 20 MB',
                'voice_note': 'Audio file · 10 MB'
              }.entries)
                ListTile(
                    title: Text(e.value), onTap: () => Navigator.pop(c, e.key))
            ])));
    if (kind == null || !mounted) return;
    setState(() => sending = true);
    try {
      final file = await openFile();
      if (file == null) return;
      final max = {
            'image': 8,
            'video': 50,
            'document': 20,
            'voice_note': 10
          }[kind]! *
          1024 *
          1024;
      if (await file.length() > max)
        throw ApiException('File exceeds the limit for this attachment type.');
      final bytes = await file.readAsBytes();
      final mime =
          lookupMimeType(file.name, headerBytes: bytes.take(32).toList()) ??
              'application/octet-stream';
      if (!mounted) return;
      final approved = kind == 'image'
          ? await showDialog<bool>(context: context, builder: (c) => AlertDialog(
              title: const Text('Send photo?'),
              content: Column(mainAxisSize: MainAxisSize.min, children: [
                ConstrainedBox(constraints: const BoxConstraints(maxHeight: 300),
                  child: Image.memory(bytes, cacheWidth: 800, fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => const Text('Cannot preview this image.'))),
                const SizedBox(height: 12),
                const Text('Photos are compressed and location metadata is removed before sharing.'),
              ]),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Send photo')),
              ],
            )) ?? false
          : await confirm(context, 'Send ${file.name}?',
              'This file will be shared with this conversation.');
      if (!approved || !mounted) return;
      await widget.api
          .upload('${path}attachment/', bytes, file.name, mime, fields: {
        'message_type': kind,
        'body': text.text.trim(),
        if (reply != null) 'reply_to': reply!['id']
      });
      text.clear();
      if (mounted) setState(() => reply = null);
      await list.currentState?.reload();
    } catch (e) {
      if (mounted) notice(context, e);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> action(String v, Json m) async {
    final endpoint = 'messaging/messages/${m['id']}/';
    if (v == 'report') {
      await report(context, widget.api, 'message', m['id'] as String);
      return;
    }
    if (v == 'reminder') {
      await remindAbout(context, widget.api, widget.group ? 'group_message' : 'message', m['id']);
      return;
    }
    if (v == 'copy') {
      await Clipboard.setData(ClipboardData(text: '${m['body'] ?? ''}'));
      return;
    }
    if (v == 'reply') {
      setState(() => reply = m);
      return;
    }
    if (v == 'edit') {
      await edit(context, title: 'Edit message', fields: [
        Field('body', 'Message', initial: '${m['body']}', max: 4000, lines: 4)
      ], save: (d) async {
        await widget.api.request(endpoint, method: 'PATCH', data: d);
      });
    } else if (v == 'forward') {
      await go(
          context,
          PeoplePage(
              api: widget.api,
              select: (p) async {
                final result = await widget.api
                    .request('${endpoint}forward/', method: 'POST', data: {
                  'recipient_user_ids': [p['user_id']]
                });
                if (rows(obj(result)['errors']).isNotEmpty)
                  throw ApiException(
                      'The recipient cannot receive this message.');
              }));
    } else if (v.startsWith('delete')) {
      if (!await confirm(
          context,
          v == 'delete_all' ? 'Delete for everyone?' : 'Delete for you?',
          v == 'delete_all'
              ? 'The message and attachment will be removed.'
              : 'The other person keeps their copy.')) return;
      await widget.api.request(
          '$endpoint${v == 'delete_me' ? '?for_me=true' : ''}',
          method: 'DELETE');
    } else {
      await widget.api
          .request('${endpoint}reactions/', method: 'POST', data: {'emoji': v});
    }
    await list.currentState?.reload();
  }

  List<PopupMenuItem<String>> messageActions(Json m) => [
    if (m['is_deleted'] != true) ...[
      const PopupMenuItem(value: 'reminder', child: Text('Remind me about this')),
      const PopupMenuItem(value: 'copy', child: Text('Copy text')),
      if (!widget.group) ...[
        if (m['is_mine'] != true) const PopupMenuItem(value: 'report', child: Text('Report message')),
        const PopupMenuItem(value: 'reply', child: Text('Reply')),
        const PopupMenuItem(value: 'forward', child: Text('Forward')),
        const PopupMenuItem(value: '👍', child: Text('React 👍')),
        const PopupMenuItem(value: '❤️', child: Text('React ❤️')),
        if (m['is_mine'] == true && m['message_type'] == 'text')
          const PopupMenuItem(value: 'edit', child: Text('Edit')),
        if (m['is_mine'] == true)
          const PopupMenuItem(value: 'delete_all', child: Text('Delete for everyone')),
      ],
    ],
    if (!widget.group) const PopupMenuItem(value: 'delete_me', child: Text('Delete for me')),
  ];

  Widget bubble(Json m, VoidCallback reload) {
    final mine = widget.group
            ? m['author'] == widget.api.userId
            : m['is_mine'] == true,
        deleted = m['is_deleted'] == true;
    final attachment = obj(m['attachment']);
    final link = Uri.tryParse('${m['body'] ?? ''}'.trim());
    final postId = link != null && !deleted && link.hasAuthority
        ? sharedPostId(link, widget.api) : null;
    return GestureDetector(
        onLongPress: () async {
          final value = await showModalBottomSheet<String>(context: context,
            builder: (c) => SafeArea(child: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [for (final item in messageActions(m))
                ListTile(title: item.child, onTap: () => Navigator.pop(c, item.value))]))));
          if (value != null && mounted) await attempt(context, () => action(value, m));
        },
        child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
            constraints: const BoxConstraints(maxWidth: 560),
            margin: const EdgeInsets.symmetric(vertical: 5),
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 10),
            decoration: BoxDecoration(
                color: mine ? const Color(0xffe2f1ee) : Colors.white,
                borderRadius: BorderRadius.circular(18)),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (postId != null)
                TextButton.icon(
                  onPressed: () => go(context, PostDetailPage(api: widget.api, id: postId)),
                  icon: const Icon(Icons.link), label: const Text('Open shared post')),
              Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(
                    child: Text(
                        mine
                            ? 'You'
                            : widget.group
                                ? personName(obj(m['creator']))
                                : widget.title,
                        style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: AppColors.secondary))),
                PopupMenuButton<String>(
                  tooltip: 'Message actions',
                  onSelected: (v) => attempt(context, () => action(v, m)),
                  itemBuilder: (_) => messageActions(m))
              ]),
              if (!deleted && m['reply_to'] != null)
                Note(obj(m['reply_to'])['deleted'] == true
                    ? 'Original message deleted'
                    : '${obj(m['reply_to'])['body'] ?? 'Attachment'}'),
              if (!deleted && attachment.isNotEmpty)
                OutlinedButton.icon(
                    onPressed: () => go(
                        context,
                        AttachmentPage(
                            api: widget.api, attachment: attachment)),
                    icon: Icon(m['message_type'] == 'voice_note' ? Icons.play_circle_outline : Icons.attach_file),
                    label: Text('${attachment['file_name']}',
                        overflow: TextOverflow.ellipsis)),
              Text(
                  deleted ? 'This message was deleted' : '${m['body'] ?? ''}',
                  style: TextStyle(
                      fontSize: 16,
                      height: 1.4,
                      fontStyle:
                          deleted ? FontStyle.italic : FontStyle.normal)),
              Text(
                  '${dateLabel(m['created_at'])}${m['edited_at'] != null ? ' · edited' : ''}${mine && !widget.group ? ' · ${m['status'] == 'read' ? 'Seen' : m['status'] ?? 'sent'}' : ''}',
                  style: const TextStyle(fontSize: 10, color: Colors.black54)),
              if (!deleted)
                Wrap(children: [
                  for (final r in rows(m['reactions']))
                    TextButton(
                        onPressed: () => attempt(context, () async {
                              await widget.api.request(
                                  'messaging/messages/${m['id']}/reactions/',
                                  method: r['reacted_by_me'] == true
                                      ? 'DELETE'
                                      : 'POST',
                                  data: {'emoji': r['emoji']});
                              reload();
                            }),
                        child: Text('${r['emoji']} ${r['count']}'))
                ])
            ]))));
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: widget.title,
      titleWidget: widget.group && chatPerson.isEmpty ? null : Row(children: [
        PhotoAvatar(api: widget.api, person: { ...chatPerson, if (peerPresence != null) 'avatar_url': peerPresence?['avatar_url'] }, size: 34),
        const SizedBox(width: 10),
        Flexible(child: Text(widget.title, overflow: TextOverflow.ellipsis)),
      ]),
      actions: [
        IconButton(tooltip: 'Remind me to follow up', icon: const Icon(Icons.add_alarm),
          onPressed: () => remindAbout(c, widget.api, widget.group ? 'group' : 'chat', widget.id)),
        if (chatPerson['user_id'] is String)
          IconButton(
              tooltip: 'View profile',
              onPressed: () => go(c,
                  PersonPage(api: widget.api, id: chatPerson['user_id'])),
              icon: const Icon(Icons.person_outline)),
        if (!widget.group)
          IconButton(
              tooltip: 'Search messages',
              onPressed: () => go(c,
                  MessageSearchPage(api: widget.api, conversation: widget.id)),
              icon: const Icon(Icons.search))
      ],
      child: Column(children: [
        if (!widget.group)
          Padding(
              padding: const EdgeInsets.all(6),
              child: Text(
                  peerTyping
                      ? 'Typing…'
                      : connected
                          ? 'Connected'
                          : 'Checking for messages periodically',
                  style: const TextStyle(fontSize: 11, color: AppColors.secondary))),
        Expanded(
            child: PageList(
                key: list,
                api: widget.api,
                path: messageListPath,
                olderFirst: true,
                empty: 'Start with hello',
                hint: 'Messages will appear here.',
                tile: bubble,
                latestAtBottom: true,
                onItemsLoaded: (_) => queueReceipts())),
        if (!widget.group && (peerPresence?['is_online'] == true || peerPresence?['last_seen_at'] != null))
          Text(peerPresence?['is_online'] == true ? 'Online' : 'Last seen ${dateLabel(peerPresence?['last_seen_at'])}', style: const TextStyle(fontSize: 12, color: AppColors.secondary)),
        if (pendingVoice != null)
          ListTile(
            leading: const Icon(Icons.mic_none),
            title: Text(sending ? 'Sending voice message…' : 'Voice message ready to retry'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              TextButton(onPressed: sending ? null : sendVoice, child: const Text('Retry')),
              IconButton(
                tooltip: 'Discard recording',
                onPressed: sending ? null : () => setState(() {
                  pendingVoice = null;
                  pendingVoiceId = null;
                }),
                icon: const Icon(Icons.close),
              ),
            ]),
          ),
        if (reply != null)
          ListTile(
              title: Text('Replying: ${reply!['body']}',
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: IconButton(
                  tooltip: 'Cancel reply',
                  onPressed: () => setState(() => reply = null),
                  icon: const Icon(Icons.close))),
        SafeArea(
            top: false,
            child: Padding(
                padding: const EdgeInsets.all(12),
                child:
                    Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  IconButton(tooltip: 'Choose emoji', onPressed: sending ? null : emoji, icon: const Icon(Icons.emoji_emotions_outlined)),
                  IconButton(tooltip: 'Record voice message', onPressed: sending || pendingVoice != null ? null : () => attempt(c, voice), icon: const Icon(Icons.mic_none)),
                  if (!widget.group)
                    IconButton(
                        tooltip: 'Attach a file',
                        onPressed: sending ? null : attach,
                        icon: const Icon(Icons.add_circle_outline)),
                  Expanded(
                      child: TextField(
                          controller: text,
                          onChanged: typing,
                          enabled: !sending,
                          minLines: 1,
                          maxLines: 5,
                          maxLength: 4000,
                          decoration: const InputDecoration(
                              hintText: 'Write a message', counterText: ''))),
                  const SizedBox(width: 8),
                  IconButton.filled(
                      tooltip: 'Send message',
                      onPressed: sending ? null : send,
                      icon: const Icon(Icons.send))
                ])))
      ]));
}

class PrivateImage extends StatefulWidget {
  const PrivateImage({super.key, required this.api, required this.url});
  final SankofaApi api;
  final String url;
  @override
  State<PrivateImage> createState() => _ImageState();
}

class _ImageState extends State<PrivateImage> {
  late Future<Uint8List> bytes;
  @override
  void initState() {
    super.initState();
    bytes = widget.api.download(widget.url);
  }

  @override
  void didUpdateWidget(covariant PrivateImage old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) bytes = widget.api.download(widget.url);
  }

  @override
  Widget build(BuildContext c) => FutureBuilder<Uint8List>(
      future: bytes,
      builder: (c, s) => s.hasData
          ? Image.memory(s.data!,
              fit: BoxFit.contain,
              cacheWidth: 800,
              errorBuilder: (_, __, ___) => const Text('Image unavailable'))
          : s.hasError
              ? const Text('Image unavailable')
              : const Center(child: CircularProgressIndicator()));
}

Future<void> shareBytes(
    BuildContext c, Uint8List bytes, String name, String mime) async {
  final box = c.findRenderObject() as RenderBox?;
  await Share.shareXFiles([XFile.fromData(bytes, name: name, mimeType: mime)],
      fileNameOverrides: [name],
      sharePositionOrigin:
          box == null ? null : box.localToGlobal(Offset.zero) & box.size);
}

class AttachmentPage extends StatefulWidget {
  const AttachmentPage(
      {super.key, required this.api, required this.attachment});
  final SankofaApi api;
  final Json attachment;
  @override
  State<AttachmentPage> createState() => _AttachmentState();
}

class _AttachmentState extends State<AttachmentPage> {
  final player = AudioPlayer();
  bool busy = false;
  @override
  void dispose() { player.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext c) => Frame(
      title: 'Attachment',
      child: ListView(padding: const EdgeInsets.all(24), children: [
        Text('${widget.attachment['file_name']}',
            style: Theme.of(c).textTheme.titleLarge),
        Text(
            '${widget.attachment['content_type']} · ${((widget.attachment['file_size'] ?? 0) / 1024).ceil()} KB'),
        const SizedBox(height: 24),
        if ('${widget.attachment['content_type']}'.startsWith('audio/')) ...[
          TextButton.icon(onPressed: () => attempt(c, () async {
            final bytes = await widget.api.download(widget.attachment['file_url']);
            if (mounted) await player.play(BytesSource(bytes, mimeType: widget.attachment['content_type']));
          }), icon: const Icon(Icons.play_arrow), label: const Text('Play voice / audio')),
          TextButton(onPressed: () => player.stop(), child: const Text('Stop playback')),
        ],
        if ('${widget.attachment['content_type']}'.startsWith('image/'))
          PrivateImage(api: widget.api, url: widget.attachment['file_url']),
        const Note(
            'Saving or sharing creates a copy outside Sankofa. Only continue on a device you trust.'),
        FilledButton.icon(
            onPressed: busy
                ? null
                : () async {
                    setState(() => busy = true);
                    await attempt(c, () async {
                      final bytes = await widget.api
                          .download(widget.attachment['file_url']);
                      if (c.mounted)
                        await shareBytes(
                            c,
                            bytes,
                            '${widget.attachment['file_name']}',
                            '${widget.attachment['content_type']}');
                    });
                    if (mounted) setState(() => busy = false);
                  },
            icon: const Icon(Icons.ios_share),
            label: Text(busy ? 'Preparing…' : 'Save or open a copy'))
      ]));
}

class MessageSearchPage extends StatefulWidget {
  const MessageSearchPage(
      {super.key, required this.api, required this.conversation});
  final SankofaApi api;
  final String conversation;
  @override
  State<MessageSearchPage> createState() => _SearchState();
}

class _SearchState extends State<MessageSearchPage> {
  String query = '';
  @override
  Widget build(BuildContext c) => Frame(
      title: 'Search this chat',
      child: Column(children: [
        Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
                decoration: const InputDecoration(
                    labelText: 'Search messages',
                    suffixIcon: Icon(Icons.search)),
                onSubmitted: (v) => setState(() => query = v.trim()))),
        Expanded(
            child: query.length < 2
                ? const Empty('Find a message',
                    'Enter at least two characters, then press search.')
                : PageList(
                    api: widget.api,
                    path:
                        'messaging/search/?q=${Uri.encodeQueryComponent(query)}&conversation_id=${widget.conversation}',
                    empty: 'No matches',
                    hint: 'Try another word.',
                    tile: (m, _) => Card(
                        child: ListTile(
                            title: Text('${m['body']}'),
                            subtitle: Text(dateLabel(m['created_at']))))))
      ]));
}
