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
import '../community/clip.dart';
import 'package:flutter/services.dart';

class ChatsPage extends StatefulWidget {
  const ChatsPage(
      {super.key, required this.api, this.selected = true, this.onUnread});
  final SankofaApi api;
  final bool selected;
  final ValueChanged<int>? onUnread;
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

  @override
  void didUpdateWidget(covariant ChatsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected && !oldWidget.selected) {
      WidgetsBinding.instance.addPostFrameCallback((_) => sync());
    }
  }

  Future<void> sync() async {
    if (!mounted ||
        !widget.selected ||
        !active ||
        syncing ||
        !widget.api.signedIn ||
        !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    syncing = true;
    try {
      await list.currentState?.reload(preserveHistory: true);
    } finally {
      syncing = false;
    }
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
      builder: (context) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
            leading: const Icon(Icons.add_alarm),
            title: const Text('Set a reminder'),
            onTap: () => Navigator.pop(context, 'reminder')),
        ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('Delete chat'),
            onTap: () => Navigator.pop(context, 'delete')),
      ])),
    );
    if (!mounted) return;
    if (option == 'reminder') {
      await remindAbout(context, widget.api, 'chat', id);
    } else if (option == 'delete' &&
        await confirm(context, 'Delete chat with ${personName(person)}?',
            'This clears the chat from your account. The other person keeps their copy.')) {
      if (!mounted) return;
      await attempt(context, () async {
        await widget.api
            .request('messaging/conversations/$id/', method: 'DELETE');
        await widget.api
            .removeLocalList('messaging/conversations/$id/messages/');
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
            path: 'messaging/conversations/?compact=true',
            cacheOnPhone: true,
            onItemsLoaded: (conversations) {
              final count = conversations.fold(
                  0,
                  (total, item) =>
                      total + ((item['unread_count'] as num?)?.toInt() ?? 0));
              widget.onUnread?.call(count);
            },
            empty: 'Say hello',
            hint: 'Start a conversation with someone you know.',
            tile: (p, reload) {
              final person = obj(p['other_participant']),
                  last = obj(p['last_message']);
              final timestamp = relativeDateLabel(p['last_message_at']);
              final unread = p['unread_count'] as int? ?? 0;
              final preview = last['is_deleted'] == true
                  ? 'Message deleted'
                  : '${last['body'] ?? ''}'.isNotEmpty
                      ? '${last['body']}'
                      : switch (last['message_type']) {
                          'voice_note' => 'Voice message',
                          'image' => 'Photo',
                          'video' => 'Video',
                          'document' => 'Attachment',
                          _ => 'Start a conversation',
                        };
              return Card(
                  child: ListTile(
                      onLongPress: () => chatOptions(p, person),
                      contentPadding: const EdgeInsets.all(16),
                      leading: PhotoAvatar(
                          key: ValueKey(person['user_id']),
                          api: widget.api,
                          person: person),
                      title: Text(personName(person),
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(preview,
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            if (timestamp.isNotEmpty)
                              Text(timestamp,
                                  style: Theme.of(c).textTheme.bodySmall),
                          ]),
                      trailing: unread > 0
                          ? Semantics(
                              label: '$unread unread messages',
                              excludeSemantics: true,
                              child: Badge(
                                  label: Text(unread > 99 ? '99+' : '$unread')))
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
      this.focusedMessage,
      this.person});
  final SankofaApi api;
  final String id, title;
  final bool group;
  final String? focusedMessage;
  final Json? person;
  @override
  State<ChatPage> createState() => _ChatState();
}

typedef _ChatUpload = ({
  Uint8List bytes,
  String name,
  String mime,
  String kind,
  String? clientId,
  String? caption,
  String? replyTo,
});

class _ChatState extends State<ChatPage> with WidgetsBindingObserver {
  final text = TextEditingController();
  final list = GlobalKey<PageListState>();
  Timer? timer;
  bool sending = false, refreshing = false, foreground = true;
  _ChatUpload? pendingUpload;
  double? uploadProgress;
  bool uploadNeedsVerification = false;
  bool confirmingExit = false;
  String? groupTextId, groupTextBody;
  Json? reply;
  late Json chatPerson = widget.person ?? {};
  Json? peerPresence;
  final submittedReadIds = <String>{};
  bool sendingReceipts = false;

  bool get isActiveChat =>
      mounted &&
      foreground &&
      widget.api.signedIn &&
      (ModalRoute.of(context)?.isCurrent ?? false);

  String get chatTitle => widget.group
      ? chatPerson['name'] as String? ?? widget.title
      : chatPerson['user_id'] == null
          ? widget.title
          : personName(chatPerson);

  void queueReceipts() {
    if (!mounted) return;
    WidgetsBinding.instance
        .addPostFrameCallback((_) => unawaited(markVisibleRead()));
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> markVisibleRead() async {
    if (!isActiveChat || sendingReceipts) return;
    final items = list.currentState?.items ?? [];
    final ids = items
        .where((item) =>
            (widget.group
                ? item['author'] != widget.api.userId
                : item['is_mine'] == false) &&
            item['is_deleted'] != true &&
            (widget.focusedMessage == null ||
                item['id'] == widget.focusedMessage))
        .map((item) => item['id'])
        .whereType<String>()
        .where((id) => !submittedReadIds.contains(id))
        .take(100)
        .toList();
    if (ids.isEmpty) return;
    sendingReceipts = true;
    try {
      await widget.api.request(
          widget.group
              ? '${path}read/'
              : 'messaging/conversations/${widget.id}/read/',
          method: 'POST',
          data: {'message_ids': ids},
          replayable: true);
      if (!widget.api.inboxChanges.isClosed) widget.api.inboxChanges.add(null);
      submittedReadIds.addAll(ids);
      queueReceipts();
    } catch (_) {
      // Keep the IDs eligible for retry on the next successful refresh.
    } finally {
      sendingReceipts = false;
    }
  }

  Future<void> loadPeer() async {
    if (!isActiveChat) return;
    if (widget.group) {
      if (chatPerson['role'] != null) return;
      try {
        final group = obj(await widget.api.request('groups/${widget.id}/'));
        if (mounted)
          setState(
              () => chatPerson = {...group, 'display_name': group['name']});
      } catch (_) {}
      return;
    }
    try {
      if (chatPerson['user_id'] == null) {
        final conversation = obj(
            await widget.api.request('messaging/conversations/${widget.id}/'));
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
        widget.focusedMessage != null ||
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
            if (event['type'] == 'chat.message' && isActiveChat)
              queueReceipts();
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

  String get messageListPath {
    final focus = widget.focusedMessage;
    if (focus != null) return '$path?focus=${Uri.encodeQueryComponent(focus)}';
    return widget.group ? '$path?chronological=true' : path;
  }

  bool get canSend =>
      chatPerson['admins_only_posting'] != true ||
      ['admin', 'owner'].contains(chatPerson['role']);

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
      await loadPeer();
    } finally {
      refreshing = false;
    }
  }

  String? sendIssue;
  String? directDraftHash, directDraftId;
  bool get safeDirectRetry =>
      obj(widget.api.me['features'])['direct_send_replay'] == true;

  Future<void> send() async {
    if (sending || pendingUpload != null || text.text.trim().isEmpty) return;
    setState(() {
      sending = true;
      sendIssue = null;
    });
    try {
      final body = text.text.trim();
      final key = '${reply?['id'] ?? ''}\u0000$body';
      if (!widget.group && safeDirectRetry && key != directDraftHash) {
        directDraftId = const Uuid().v4();
        directDraftHash = key;
      }
      if (widget.group && body != groupTextBody) {
        groupTextId = const Uuid().v4();
        groupTextBody = body;
      }
      await widget.api.request(path, method: 'POST', data: {
        'body': body,
        if (widget.group || safeDirectRetry)
          'client_id': widget.group ? groupTextId : directDraftId,
        if (reply != null && !widget.group) 'reply_to': reply!['id']
      });
      if (!mounted) return;
      text.clear();
      groupTextId = groupTextBody = directDraftId = directDraftHash = null;
      setState(() => reply = null);
      await list.currentState?.reload(preserveHistory: true);
    } catch (e) {
      if (mounted)
        setState(() => sendIssue = e is ApiException && e.isConnectionIssue
            ? (widget.group || safeDirectRetry
                ? 'Send could not be confirmed. Tap Send again when the connection returns.'
                : 'Send could not be confirmed. Check the conversation before resending.')
            : '$e');
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> voice() async {
    if (sending || pendingUpload != null) return;
    final bytes = await go<Uint8List>(context, const VoiceRecorderPage());
    if (bytes == null || !mounted) return;
    await sendUpload((
      bytes: bytes,
      name: 'voice-message.wav',
      mime: 'audio/wav',
      kind: 'voice_note',
      clientId: newUploadId(),
      caption: null,
      replyTo: null,
    ));
  }

  String? newUploadId() =>
      widget.group || safeDirectRetry ? const Uuid().v4() : null;

  Future<void> retryUpload() async {
    final upload = pendingUpload;
    if (sending || !canSend || upload == null) return;
    if (uploadNeedsVerification &&
        !await confirm(context, 'Send this attachment again?',
            'Check the conversation first. If the previous attempt went through, sending again can create a second message.',
            action: 'Send again')) return;
    if (mounted && !sending && upload == pendingUpload) {
      await sendUpload(upload);
    }
  }

  Future<void> sendUpload(_ChatUpload upload) async {
    setState(() {
      sending = true;
      pendingUpload = upload;
      uploadProgress = null;
      uploadNeedsVerification = false;
      sendIssue = null;
    });
    try {
      await widget.api.upload(
        '${path}attachment/',
        upload.bytes,
        upload.name,
        upload.mime,
        responseTimeout: const Duration(seconds: 120),
        onProgress: (fraction) {
          if (mounted && sending && pendingUpload == upload) {
            setState(() => uploadProgress = fraction == 1 ? null : fraction);
          }
        },
        fields: {
          'message_type': upload.kind,
          if (upload.clientId != null) 'client_id': upload.clientId,
          if (upload.caption != null) 'body': upload.caption,
          if (upload.replyTo != null) 'reply_to': upload.replyTo,
        },
      );
      if (!mounted) return;
      if (upload.caption != null) text.clear();
      setState(() {
        pendingUpload = null;
        if (upload.caption != null) reply = null;
      });
      await list.currentState?.reload(preserveHistory: true);
    } catch (e) {
      if (!mounted) return;
      final interrupted = e is ApiException && e.isConnectionIssue;
      setState(() {
        uploadNeedsVerification = upload.clientId == null && interrupted;
        sendIssue = interrupted
            ? (uploadNeedsVerification
                ? 'Send could not be confirmed. Check the conversation before retrying.'
                : 'Upload interrupted. Retry when your connection returns.')
            : '$e';
      });
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> emoji() async {
    final chosen = await showModalBottomSheet<String>(
        context: context,
        builder: (c) => SafeArea(
            child: Padding(
                padding: const EdgeInsets.all(20),
                child: Wrap(spacing: 10, children: [
                  for (final e in [
                    '😀',
                    '😂',
                    '😍',
                    '🥰',
                    '😊',
                    '😢',
                    '🙏',
                    '👍',
                    '❤️',
                    '🎉',
                    '🔥',
                    '💪',
                    '👏',
                    '✅',
                    '🇸🇱',
                    '🌍'
                  ])
                    TextButton(
                        onPressed: () => Navigator.pop(c, e),
                        child: Text(e, style: const TextStyle(fontSize: 28)))
                ]))));
    if (chosen != null && mounted) {
      final selection = text.selection;
      final start = selection.isValid ? selection.start : text.text.length;
      final end = selection.isValid ? selection.end : text.text.length;
      text.value = TextEditingValue(
          text: text.text.replaceRange(start, end, chosen),
          selection: TextSelection.collapsed(offset: start + chosen.length));
    }
  }

  Future<void> attach() async {
    if (sending || pendingUpload != null) return;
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
          ? await showDialog<bool>(
                  context: context,
                  builder: (c) => AlertDialog(
                        title: const Text('Send photo?'),
                        content:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 300),
                              child: Image.memory(bytes,
                                  cacheWidth: 800,
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, __, ___) => const Text(
                                      'Cannot preview this image.'))),
                          const SizedBox(height: 12),
                          const Text(
                              'Photos are compressed and location metadata is removed before sharing.'),
                        ]),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(c, false),
                              child: const Text('Cancel')),
                          FilledButton(
                              onPressed: () => Navigator.pop(c, true),
                              child: const Text('Send photo')),
                        ],
                      )) ??
              false
          : await confirm(context, 'Send ${file.name}?',
              'This file will be shared with this conversation.',
              action: 'Send file');
      if (!approved || !mounted) return;
      await sendUpload((
        bytes: bytes,
        name: file.name,
        mime: mime,
        kind: kind,
        clientId: newUploadId(),
        caption: text.text.trim(),
        replyTo: reply?['id'] as String?,
      ));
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
      await remindAbout(context, widget.api,
          widget.group ? 'group_message' : 'message', m['id']);
      return;
    }
    if (v == 'copy') {
      await Clipboard.setData(ClipboardData(text: '${m['body'] ?? ''}'));
      return;
    }
    if (v == 'reply') {
      if (!sending && pendingUpload == null) setState(() => reply = m);
      return;
    }
    if (v == 'edit') {
      await edit(context, title: 'Edit message', fields: [
        Field('body', 'Message', initial: '${m['body']}', max: 4000, lines: 4)
      ], save: (d) async {
        await widget.api.request(endpoint, method: 'PATCH', data: d);
      });
    } else if (v == 'forward') {
      final sent = await go<bool>(
          context,
          ForwardMessagePage(
              api: widget.api,
              message: m,
              sourceGroup: widget.group ? widget.id : null));
      if (sent == true && mounted) notice(context, 'Message forwarded.');
      return;
    } else if (v == 'remove_group') {
      if (!await confirm(context, 'Remove group message?',
          'This removes the message for all members.',
          action: 'Remove message', destructive: true)) return;
      await widget.api.request('$path${m['id']}/', method: 'DELETE');
    } else if (v.startsWith('delete')) {
      if (!await confirm(
          context,
          v == 'delete_all' ? 'Delete for everyone?' : 'Delete for you?',
          v == 'delete_all'
              ? 'The message and attachment will be removed.'
              : 'The other person keeps their copy.',
          action: 'Delete message',
          destructive: true)) return;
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
          const PopupMenuItem(
              value: 'reminder', child: Text('Remind me about this')),
          const PopupMenuItem(value: 'copy', child: Text('Copy text')),
          const PopupMenuItem(value: 'forward', child: Text('Forward')),
          if (widget.group &&
              (m['author'] == widget.api.userId ||
                  ['admin', 'owner'].contains(chatPerson['role'])))
            const PopupMenuItem(
                value: 'remove_group', child: Text('Remove from group')),
          if (!widget.group) ...[
            if (m['is_mine'] != true)
              const PopupMenuItem(
                  value: 'report', child: Text('Report message')),
            if (!sending && pendingUpload == null)
              const PopupMenuItem(value: 'reply', child: Text('Reply')),
            const PopupMenuItem(value: '👍', child: Text('React 👍')),
            const PopupMenuItem(value: '❤️', child: Text('React ❤️')),
            if (m['is_mine'] == true && m['message_type'] == 'text')
              const PopupMenuItem(value: 'edit', child: Text('Edit')),
            if (m['is_mine'] == true)
              const PopupMenuItem(
                  value: 'delete_all', child: Text('Delete for everyone')),
          ],
        ],
        if (!widget.group)
          const PopupMenuItem(value: 'delete_me', child: Text('Delete for me')),
      ];

  Widget bubble(Json m, VoidCallback reload) {
    final scheme = Theme.of(context).colorScheme;
    final mine = widget.group
            ? m['author'] == widget.api.userId
            : m['is_mine'] == true,
        deleted = m['is_deleted'] == true;
    final attachment = obj(m['attachment']);
    final link = Uri.tryParse('${m['body'] ?? ''}'.trim());
    final postId = link != null && !deleted && link.hasAuthority
        ? sharedPostId(link, widget.api)
        : null;
    return GestureDetector(
        onLongPress: () async {
          final value = await showModalBottomSheet<String>(
              context: context,
              builder: (c) => SafeArea(
                      child: SingleChildScrollView(
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                    for (final item in messageActions(m))
                      ListTile(
                          title: item.child,
                          onTap: () => Navigator.pop(c, item.value))
                  ]))));
          if (value != null && mounted)
            await attempt(context, () => action(value, m));
        },
        child: Align(
            alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
                constraints: const BoxConstraints(maxWidth: 560),
                margin: const EdgeInsets.symmetric(vertical: 5),
                padding: const EdgeInsets.fromLTRB(14, 8, 8, 10),
                decoration: BoxDecoration(
                    color: m['id'] == widget.focusedMessage
                        ? Theme.of(context).colorScheme.secondaryContainer
                        : mine
                            ? scheme.secondaryContainer
                            : scheme.surface,
                    borderRadius: BorderRadius.only(
                      topLeft: const Radius.circular(18),
                      topRight: const Radius.circular(18),
                      bottomLeft: Radius.circular(mine ? 18 : 5),
                      bottomRight: Radius.circular(mine ? 5 : 18),
                    )),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (m['id'] == widget.focusedMessage)
                        const Text('Linked message',
                            style: TextStyle(fontWeight: FontWeight.bold)),
                      if (m['is_forwarded'] == true)
                        const Text('Forwarded',
                            style: TextStyle(
                                fontSize: 11, fontStyle: FontStyle.italic)),
                      if (postId != null)
                        TextButton.icon(
                            onPressed: () => go(context,
                                PostDetailPage(api: widget.api, id: postId)),
                            icon: const Icon(Icons.link),
                            label: const Text('Open shared Echo')),
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        Flexible(
                            child: Text(
                                mine
                                    ? 'You'
                                    : widget.group
                                        ? personName(obj(m['creator']))
                                        : chatTitle,
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: scheme.secondary))),
                        PopupMenuButton<String>(
                            tooltip: 'Message actions',
                            onSelected: (v) =>
                                attempt(context, () => action(v, m)),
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
                            icon: Icon(m['message_type'] == 'voice_note'
                                ? Icons.play_circle_outline
                                : Icons.attach_file),
                            label: Text('${attachment['file_name']}',
                                overflow: TextOverflow.ellipsis)),
                      Text(
                          deleted
                              ? 'This message was deleted'
                              : '${m['body'] ?? ''}',
                          style: TextStyle(
                              fontSize: 16,
                              height: 1.4,
                              fontStyle: deleted
                                  ? FontStyle.italic
                                  : FontStyle.normal)),
                      Wrap(
                          spacing: EchoSpace.sm,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                                '${dateLabel(m['created_at'])}${m['edited_at'] != null ? ' · Edited' : ''}',
                                style: Theme.of(context).textTheme.bodySmall),
                            if (mine && !deleted)
                              Text(
                                switch (m['status']) {
                                  'read' => 'Read',
                                  'delivered' => 'Delivered',
                                  _ => 'Sent'
                                },
                                style: Theme.of(context)
                                    .textTheme
                                    .labelMedium
                                    ?.copyWith(color: scheme.secondary),
                              ),
                          ]),
                      if (!deleted)
                        Wrap(children: [
                          for (final r in rows(m['reactions']))
                            TextButton(
                                onPressed: () => attempt(context, () async {
                                      await widget.api.request(
                                          'messaging/messages/${m['id']}/reactions/',
                                          method: r['reacted_by_me'] == true ? 'DELETE' : 'POST',
                                          data: {'emoji': r['emoji']});
                                      reload();
                                    }),
                                child: Text('${r['emoji']} ${r['count']}'))
                        ])
                    ]))));
  }

  @override
  Widget build(BuildContext c) => PopScope(
        canPop: pendingUpload == null,
        onPopInvokedWithResult: (popped, _) async {
          if (popped || pendingUpload == null || confirmingExit) return;
          confirmingExit = true;
          final leave = await confirm(
            c,
            'Leave this conversation?',
            sending
                ? 'The attachment may still be sent. Check the conversation when you return.'
                : 'The pending attachment will be discarded from this screen.',
            action: 'Leave conversation',
            destructive: true,
          );
          confirmingExit = false;
          if (leave && c.mounted) Navigator.of(c).pop();
        },
        child: _chatFrame(c),
      );

  Widget _chatFrame(BuildContext c) => Frame(
      title: chatTitle,
      titleWidget: widget.group && chatPerson.isEmpty
          ? null
          : Row(children: [
              PhotoAvatar(
                  api: widget.api,
                  person: {
                    ...chatPerson,
                    if (peerPresence != null)
                      'avatar_url': peerPresence?['avatar_url']
                  },
                  size: 34),
              const SizedBox(width: 10),
              Flexible(child: Text(chatTitle, overflow: TextOverflow.ellipsis)),
            ]),
      actions: [
        IconButton(
            tooltip: 'Remind me to follow up',
            icon: const Icon(Icons.add_alarm),
            onPressed: () => remindAbout(
                c, widget.api, widget.group ? 'group' : 'chat', widget.id)),
        if (chatPerson['user_id'] is String)
          IconButton(
              tooltip: 'View profile',
              onPressed: () =>
                  go(c, PersonPage(api: widget.api, id: chatPerson['user_id'])),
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
                  style: Theme.of(c).textTheme.bodySmall)),
        Expanded(
            child: PageList(
                key: list,
                api: widget.api,
                path: messageListPath,
                cacheOnPhone: widget.focusedMessage == null,
                olderFirst: true,
                empty: 'Start with hello',
                hint: 'Messages will appear here.',
                tile: bubble,
                latestAtBottom: true,
                onItemsLoaded: (_) => queueReceipts())),
        if (!widget.group &&
            (peerPresence?['is_online'] == true ||
                peerPresence?['last_seen_at'] != null))
          Text(
              peerPresence?['is_online'] == true
                  ? 'Online'
                  : 'Last seen ${dateLabel(peerPresence?['last_seen_at'])}',
              style: Theme.of(c).textTheme.bodySmall),
        if (widget.focusedMessage != null)
          TextButton.icon(
              icon: const Icon(Icons.chat_outlined),
              label: const Text('Open full chat'),
              onPressed: () => Navigator.of(c).pushReplacement(
                  MaterialPageRoute<void>(
                      builder: (_) => ChatPage(
                          api: widget.api,
                          id: widget.id,
                          title: widget.title,
                          group: widget.group,
                          person: chatPerson)))),
        if (widget.focusedMessage == null && pendingUpload != null)
          ListTile(
            leading: Icon(pendingUpload?.kind == 'voice_note'
                ? Icons.mic_none
                : Icons.attach_file),
            title: Text(pendingUpload!.name,
                maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: sending ? const Text('Sending attachment…') : null,
            trailing: sending
                ? null
                : Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                        tooltip: 'Retry attachment',
                        onPressed: canSend ? retryUpload : null,
                        icon: const Icon(Icons.refresh)),
                    IconButton(
                      tooltip: 'Discard attachment',
                      onPressed: () => setState(() {
                        pendingUpload = null;
                        sendIssue = null;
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
                  onPressed: sending || pendingUpload != null
                      ? null
                      : () => setState(() => reply = null),
                  icon: const Icon(Icons.close))),
        if (widget.focusedMessage == null && !canSend)
          const Note('Only admins can send messages in this group.'),
        if (widget.focusedMessage == null && sending)
          LinearProgressIndicator(
              value: pendingUpload == null ? null : uploadProgress,
              semanticsLabel: pendingUpload == null
                  ? 'Sending message'
                  : 'Sending attachment'),
        if (widget.focusedMessage == null && sendIssue != null)
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: EchoSpace.md),
              child: Note(sendIssue!, tone: NoteTone.warning)),
        if (widget.focusedMessage == null && canSend)
          SafeArea(
              top: false,
              child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Expanded(
                          child: TextField(
                              controller: text,
                              onChanged: typing,
                              enabled: !sending && pendingUpload == null,
                              minLines: 1,
                              maxLines: 5,
                              maxLength: 4000,
                              decoration: const InputDecoration(
                                  hintText: 'Write a message',
                                  counterText: ''))),
                      const SizedBox(width: 8),
                      IconButton.filled(
                          tooltip: 'Send message',
                          onPressed:
                              sending || pendingUpload != null ? null : send,
                          icon: const Icon(Icons.send))
                    ]),
                    Row(children: [
                      IconButton(
                          tooltip: 'Choose emoji',
                          onPressed:
                              sending || pendingUpload != null ? null : emoji,
                          icon: const Icon(Icons.emoji_emotions_outlined)),
                      IconButton(
                          tooltip: 'Record voice message',
                          onPressed: sending || pendingUpload != null
                              ? null
                              : () => attempt(c, voice),
                          icon: const Icon(Icons.mic_none)),
                      if (!widget.group)
                        IconButton(
                            tooltip: 'Attach a file',
                            onPressed: sending || pendingUpload != null
                                ? null
                                : attach,
                            icon: const Icon(Icons.attach_file)),
                    ]),
                  ])))
      ]));
}

class PrivateImage extends StatefulWidget {
  const PrivateImage(
      {super.key, required this.api, required this.url, this.attachment});
  final SankofaApi api;
  final String url;
  final Json? attachment;
  @override
  State<PrivateImage> createState() => _ImageState();
}

class _ImageState extends State<PrivateImage> {
  late Future<Uint8List> bytes;
  Future<Uint8List> load() => widget.attachment == null
      ? widget.api.download(widget.url)
      : widget.api
          .downloadChatAttachment(widget.url, attachment: widget.attachment);
  @override
  void initState() {
    super.initState();
    bytes = load();
  }

  @override
  void didUpdateWidget(covariant PrivateImage old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) bytes = load();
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
              ? TextButton(
                  onPressed: () => setState(() => bytes = load()),
                  child: const Text('Image unavailable · Retry'))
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
  bool busy = false;
  String get url => widget.attachment['file_url'] as String;
  String get mime => widget.attachment['content_type'] as String;

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Attachment',
      child: ListView(padding: const EdgeInsets.all(24), children: [
        Text('${widget.attachment['file_name']}',
            style: Theme.of(c).textTheme.titleLarge),
        Text(
            '${widget.attachment['content_type']} · ${((widget.attachment['file_size'] ?? 0) / 1024).ceil()} KB'),
        const SizedBox(height: 24),
        if (mime.startsWith('audio/'))
          VoicePlayback(
            load: () => widget.api
                .downloadChatAttachment(url, attachment: widget.attachment),
            mime: mime,
            seconds: (widget.attachment['duration_seconds'] as num?)?.toInt(),
          ),
        if ('${widget.attachment['content_type']}'.startsWith('image/'))
          PrivateImage(
              api: widget.api, url: url, attachment: widget.attachment),
        if (mime.startsWith('video/'))
          OutlinedButton.icon(
              icon: const Icon(Icons.play_circle_outline),
              label: const Text('Play video'),
              onPressed: () => go(
                  c,
                  ClipPage(
                      load: () => widget.api.downloadChatAttachment(url,
                          attachment: widget.attachment)))),
        const Note(
            'Opened attachments are kept in ${EchoBrand.name} for offline access on this phone.'),
        FilledButton.icon(
            onPressed: busy
                ? null
                : () async {
                    setState(() => busy = true);
                    await attempt(c, () async {
                      final bytes = await widget.api.downloadChatAttachment(url,
                          attachment: widget.attachment);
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

class DownloadedAttachmentsPage extends StatefulWidget {
  const DownloadedAttachmentsPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<DownloadedAttachmentsPage> createState() =>
      _DownloadedAttachmentsState();
}

class _DownloadedAttachmentsState extends State<DownloadedAttachmentsPage> {
  late Future<List<Json>> saved = widget.api.downloadedAttachments();

  Future<void> clear() async {
    if (!await confirm(context, 'Clear downloads?',
            'You can download attachments again from their chats.') ||
        !mounted) return;
    await attempt(context, () async {
      await widget.api.clearDownloadedMedia();
      if (mounted) setState(() => saved = widget.api.downloadedAttachments());
    });
  }

  @override
  Widget build(BuildContext context) => Frame(
        title: 'Chat downloads',
        actions: [TextButton(onPressed: clear, child: const Text('Clear all'))],
        child: FutureBuilder<List<Json>>(
            future: saved,
            builder: (c, snapshot) {
              final files = snapshot.data;
              if (files == null)
                return const Center(child: CircularProgressIndicator());
              if (files.isEmpty)
                return const Empty('No downloads yet',
                    'Open an attachment in a chat to keep it on this phone.');
              return ListView.builder(
                itemCount: files.length,
                itemBuilder: (c, i) {
                  final attachment = files[i];
                  final type = '${attachment['content_type']}';
                  return ListTile(
                    leading: Icon(type.startsWith('audio/')
                        ? Icons.mic_none
                        : type.startsWith('video/')
                            ? Icons.movie_outlined
                            : type.startsWith('image/')
                                ? Icons.image_outlined
                                : Icons.attach_file),
                    title: Text('${attachment['file_name']}'),
                    subtitle: const Text('Saved on this phone'),
                    onTap: () => go(
                        c,
                        AttachmentPage(
                            api: widget.api, attachment: attachment)),
                  );
                },
              );
            }),
      );
}

class ForwardMessagePage extends StatefulWidget {
  const ForwardMessagePage(
      {super.key, required this.api, required this.message, this.sourceGroup});
  final SankofaApi api;
  final Json message;
  final String? sourceGroup;

  @override
  State<ForwardMessagePage> createState() => _ForwardMessageState();
}

class _ForwardMessageState extends State<ForwardMessagePage> {
  bool busy = false;
  final clientId = const Uuid().v4();
  bool get supportsGroup =>
      widget.sourceGroup != null ||
      const ['text', 'voice_note'].contains(widget.message['message_type']);

  Future<void> toPerson(Json person) async {
    final userId = person['user_id'];
    final source = widget.sourceGroup;
    final message = widget.message['id'];
    if (source != null) {
      await widget.api.request('groups/$source/messages/$message/forward/',
          method: 'POST', data: {'recipient_user_id': userId});
      return;
    }
    final result = obj(await widget.api
        .request('messaging/messages/$message/forward/', method: 'POST', data: {
      'recipient_user_ids': [userId]
    }));
    if (rows(result['forwarded']).isEmpty) {
      throw ApiException('This person cannot receive the message.');
    }
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Forward message',
      child: PageList(
        api: widget.api,
        path: 'groups/',
        header: ListTile(
            leading: const Icon(Icons.person_outline),
            title: const Text('Send to a person'),
            onTap: busy
                ? null
                : () async {
                    final sent = await go<bool>(
                        c, PeoplePage(api: widget.api, select: toPerson));
                    if (sent == true && c.mounted) Navigator.pop(c, true);
                  }),
        empty: 'No groups to forward to',
        hint: 'Choose a person above to forward to a private chat.',
        tile: (g, _) => ListTile(
            leading: const Icon(Icons.groups_outlined),
            title: Text('${g['name']}'),
            enabled: !busy &&
                supportsGroup &&
                (g['admins_only_posting'] != true ||
                    ['admin', 'owner'].contains(g['role'])),
            onTap: () async {
              setState(() => busy = true);
              await attempt(c, () async {
                await widget.api.request('groups/${g['id']}/messages/forward/',
                    method: 'POST',
                    replayable: true,
                    data: {
                      'client_id': clientId,
                      'source_id': widget.message['id'],
                      'source_kind':
                          widget.sourceGroup == null ? 'direct' : 'group',
                      if (widget.sourceGroup != null)
                        'source_group': widget.sourceGroup
                    });
                if (c.mounted) Navigator.pop(c, true);
              });
              if (mounted) setState(() => busy = false);
            }),
      ));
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
