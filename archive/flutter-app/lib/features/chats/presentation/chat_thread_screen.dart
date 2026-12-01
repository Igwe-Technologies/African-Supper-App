import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_theme.dart';
import '../data/chat_thread_controller.dart';
import '../data/chats_provider.dart';
import '../data/voice_note_recorder.dart';
import '../domain/message.dart';
import 'forward_message_screen.dart';
import 'message_search_screen.dart';
import 'widgets/chat_time_format.dart';
import 'widgets/message_bubble.dart';
import 'widgets/message_composer.dart';

/// Open 1:1 conversation screen: message history (with "load older"
/// on scroll-to-top), live updates over the shared WebSocket (new
/// messages, typing, read receipts, presence), and the composer for
/// sending text/attachments.
class ChatThreadScreen extends StatefulWidget {
  const ChatThreadScreen({super.key, required this.conversationId});

  final String conversationId;

  @override
  State<ChatThreadScreen> createState() => _ChatThreadScreenState();
}

class _ChatThreadScreenState extends State<ChatThreadScreen> {
  late ChatThreadController _controller;
  final _scrollController = ScrollController();
  ChatMessage? _replyTarget;

  @override
  void initState() {
    super.initState();
    final chats = context.read<ChatsProvider>();
    _controller = ChatThreadController(
      conversationId: widget.conversationId,
      repository: chats.repository,
      socket: chats.socket,
      chatsProvider: chats,
    );
    _controller.loadInitial();
    _scrollController.addListener(_onScroll);
  }

  void _onScroll() {
    if (_scrollController.position.pixels <= 80 &&
        !_controller.loadingMore &&
        _controller.hasMore) {
      _controller.loadMore();
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pickAndSendImage(ImageSource source) async {
    Navigator.of(context).pop(); // close attach sheet
    final picker = ImagePicker();
    final XFile? file = await picker.pickImage(
      source: source,
      imageQuality: 85,
    );
    if (file == null) return;
    final bytes = await file.readAsBytes();
    await _controller.sendAttachment(
      messageType: 'image',
      bytes: bytes,
      filename: file.name,
    );
  }

  Future<void> _pickAndSendVideo(ImageSource source) async {
    Navigator.of(context).pop(); // close attach sheet
    final picker = ImagePicker();
    final XFile? file = await picker.pickVideo(source: source);
    if (file == null) return;
    _showUploadingSnackBar('Sending video…');
    final bytes = await file.readAsBytes();
    await _controller.sendAttachment(
      messageType: 'video',
      bytes: bytes,
      filename: file.name.isNotEmpty ? file.name : 'video.mp4',
    );
  }

  /// Document picker allows any file type - the backend validates
  /// size/content-type server-side (see MessageAttachmentView), so
  /// there's no need to duplicate that allow-list client-side.
  Future<void> _pickAndSendDocument() async {
    Navigator.of(context).pop(); // close attach sheet
    final result = await FilePicker.pickFiles(withData: true);
    if (result == null || result.files.isEmpty) return;
    final picked = result.files.first;
    final bytes = picked.bytes;
    if (bytes == null) {
      // Should only happen if withData somehow wasn't honored on a
      // given platform - fail soft rather than crash the composer.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not read the selected file.')),
        );
      }
      return;
    }
    _showUploadingSnackBar('Sending document…');
    await _controller.sendAttachment(
      messageType: 'document',
      bytes: bytes,
      filename: picked.name,
    );
  }

  void _showUploadingSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  void _showAttachSheet() {
    showModalBottomSheet(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo, color: AppColors.primary),
              title: const Text('Photo from gallery'),
              onTap: () => _pickAndSendImage(ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt, color: AppColors.primary),
              title: const Text('Take a photo'),
              onTap: () => _pickAndSendImage(ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(
                Icons.videocam_outlined,
                color: AppColors.primary,
              ),
              title: const Text('Video from gallery'),
              onTap: () => _pickAndSendVideo(ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(
                Icons.videocam,
                color: AppColors.primary,
              ),
              title: const Text('Record a video'),
              onTap: () => _pickAndSendVideo(ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(
                Icons.insert_drive_file_outlined,
                color: AppColors.primary,
              ),
              title: const Text('Document'),
              onTap: _pickAndSendDocument,
            ),
            ListTile(
              leading: const Icon(Icons.close),
              title: const Text('Cancel'),
              onTap: () => Navigator.of(sheetContext).pop(),
            ),
          ],
        ),
      ),
    );
  }

  void _showMessageActions(ChatMessage message) {
    showModalBottomSheet(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.reply),
              title: const Text('Reply'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                setState(() => _replyTarget = message);
              },
            ),
            ListTile(
              leading: const Icon(Icons.emoji_emotions_outlined),
              title: const Text('React'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _showEmojiPicker(message);
              },
            ),
            if (!message.isDeleted)
              ListTile(
                leading: const Icon(Icons.forward),
                title: const Text('Forward'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _openForwardScreen(message);
                },
              ),
            if (message.isMine && message.messageType.value == 'text')
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _showEditDialog(message);
                },
              ),
            if (message.isMine)
              ListTile(
                leading: const Icon(
                  Icons.delete_outline,
                  color: AppColors.danger,
                ),
                title: const Text(
                  'Delete for everyone',
                  style: TextStyle(color: AppColors.danger),
                ),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _controller.deleteMessage(message.id);
                },
              ),
            ListTile(
              leading: const Icon(Icons.delete_sweep_outlined),
              title: const Text('Delete for me'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _controller.deleteMessage(message.id, forMeOnly: true);
              },
            ),
          ],
        ),
      ),
    );
  }

  /// Full emoji keyboard for reacting to a message - replaces the old
  /// hardcoded "React 👍" action. Uses [_controller.react] the same way
  /// the old single-emoji action did; the backend upserts one reaction
  /// per (message, user) pair (see ReactionView.post -> update_or_create),
  /// so re-tapping this after already reacting simply replaces the
  /// emoji rather than stacking multiple reactions.
  void _showEmojiPicker(ChatMessage message) {
    showModalBottomSheet(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: SizedBox(
            height: 320,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      const Text(
                        'React with',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: EmojiPicker(
                    onEmojiSelected: (category, emoji) {
                      Navigator.of(sheetContext).pop();
                      _controller.react(message.id, emoji.emoji);
                    },
                    config: const Config(
                      height: 280,
                      emojiViewConfig: EmojiViewConfig(columns: 8),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Opens [ForwardMessageScreen] to pick one or more recipients, then
  /// forwards [message] to each via the already-implemented
  /// `ChatThreadController.forward` (backend `forwardMessage()`), and
  /// surfaces a summary of successes/failures once it returns.
  Future<void> _openForwardScreen(ChatMessage message) async {
    final result = await Navigator.of(context).push<ForwardOutcome>(
      MaterialPageRoute(
        builder: (_) => ChangeNotifierProvider<ChatThreadController>.value(
          value: _controller,
          child: ForwardMessageScreen(message: message),
        ),
      ),
    );
    if (result == null || !mounted) return;
    final message2 = result.summaryMessage;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message2)));
  }

  Future<void> _showEditDialog(ChatMessage message) async {
    final controller = TextEditingController(text: message.body);
    final newBody = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Edit message'),
        content: TextField(
          controller: controller,
          maxLines: 4,
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (newBody != null &&
        newBody.trim().isNotEmpty &&
        newBody.trim() != message.body) {
      await _controller.editMessage(message.id, newBody.trim());
    }
  }

  void _handleSend(String text) {
    _controller.sendText(text, replyTo: _replyTarget?.id);
    setState(() => _replyTarget = null);
  }

  void _handleVoiceNote(VoiceNoteRecording recording) {
    _controller.sendAttachment(
      messageType: 'voice_note',
      bytes: recording.bytes,
      filename: recording.filename,
      durationSeconds: recording.durationSeconds,
    );
    setState(() => _replyTarget = null);
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<ChatThreadController>.value(
      value: _controller,
      child: Consumer<ChatThreadController>(
        builder: (context, controller, _) {
          return Scaffold(
            appBar: AppBar(
              title: _buildTitle(controller),
              actions: [
                IconButton(
                  icon: const Icon(Icons.search),
                  tooltip: 'Search in conversation',
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          MessageSearchScreen(conversationId: widget.conversationId),
                    ),
                  ),
                ),
              ],
            ),
            body: SafeArea(
              child: Column(
                children: [
                  Expanded(child: _buildMessageList(controller)),
                  MessageComposer(
                    onSendText: _handleSend,
                    onAttachPressed: _showAttachSheet,
                    onTypingChanged: (isTyping) =>
                        controller.notifyTyping(isTyping),
                    onSendVoiceNote: _handleVoiceNote,
                    replyTarget: _replyTarget,
                    onCancelReply: () => setState(() => _replyTarget = null),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTitle(ChatThreadController controller) {
    final conversationsProvider = context.watch<ChatsProvider>();
    final conversation = conversationsProvider.conversations.firstWhere(
      (c) => c.id == widget.conversationId,
      orElse: () => conversationsProvider.conversations.isEmpty
          ? throw StateError('no conversations')
          : conversationsProvider.conversations.first,
    );
    final other = conversation.otherParticipant;
    final subtitle = controller.isOtherUserTyping
        ? 'typing…'
        : (other?.isOnline ?? false)
        ? 'Online'
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(other?.nameForDisplay ?? 'Chat'),
        if (subtitle != null)
          Text(
            subtitle,
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
              fontWeight: FontWeight.normal,
            ),
          ),
      ],
    );
  }

  Widget _buildMessageList(ChatThreadController controller) {
    if (controller.loading && controller.messages.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (controller.lastError != null && controller.messages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(controller.lastError!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: controller.loadInitial,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }
    if (controller.messages.isEmpty) {
      return const Center(
        child: Text(
          'No messages yet. Say hello 👋',
          style: TextStyle(color: AppColors.textSecondary),
        ),
      );
    }

    final messages = controller.messages;
    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: messages.length + (controller.loadingMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (controller.loadingMore && index == 0) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          );
        }
        final messageIndex = index - (controller.loadingMore ? 1 : 0);
        final message = messages[messageIndex];
        final showDateHeader =
            messageIndex == 0 ||
            !_isSameDay(
              messages[messageIndex - 1].createdAt,
              message.createdAt,
            );
        return Column(
          children: [
            if (showDateHeader) _DateHeader(date: message.createdAt),
            MessageBubble(
              message: message,
              onLongPress: () => _showMessageActions(message),
            ),
          ],
        );
      },
    );
  }

  bool _isSameDay(DateTime a, DateTime b) {
    final aLocal = a.toLocal();
    final bLocal = b.toLocal();
    return aLocal.year == bLocal.year &&
        aLocal.month == bLocal.month &&
        aLocal.day == bLocal.day;
  }
}

class _DateHeader extends StatelessWidget {
  const _DateHeader({required this.date});

  final DateTime date;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.background,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            formatDaySeparator(date),
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
