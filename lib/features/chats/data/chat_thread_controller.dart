import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/network/api_client.dart';
import '../domain/message.dart';
import '../domain/message_type.dart';
import 'chat_repository.dart';
import 'chat_socket_service.dart';
import 'chats_provider.dart';

/// Per-open-conversation state: message history (with older-page
/// loading), live updates via the shared [ChatSocketService], typing
/// indicator, and send/edit/delete/react/forward actions.
///
/// One instance is created per [ChatThreadScreen] (see presentation/)
/// and disposed when the screen closes - unlike [ChatsProvider], which
/// lives for the whole app session.
class ChatThreadController extends ChangeNotifier {
  ChatThreadController({
    required this.conversationId,
    required ChatRepository repository,
    required ChatSocketService socket,
    ChatsProvider? chatsProvider,
  }) : _repository = repository,
       _socket = socket,
       _chatsProvider = chatsProvider {
    _eventSubscription = _socket.events.listen(_onSocketEvent);
    _socket.joinConversation(conversationId);
  }

  final String conversationId;
  final ChatRepository _repository;
  final ChatSocketService _socket;
  final ChatsProvider? _chatsProvider;
  StreamSubscription<ChatSocketEvent>? _eventSubscription;

  List<ChatMessage> _messages = [];
  bool _loading = false;
  bool _loadingMore = false;
  String? _nextCursor;
  String? _lastError;
  final Set<String> _typingUserIds = {};
  Timer? _typingDebounce;

  List<ChatMessage> get messages => _messages;
  bool get loading => _loading;
  bool get loadingMore => _loadingMore;
  bool get hasMore => _nextCursor != null;
  String? get lastError => _lastError;
  bool get isOtherUserTyping => _typingUserIds.isNotEmpty;

  Future<void> loadInitial() async {
    _loading = true;
    _lastError = null;
    notifyListeners();
    try {
      final page = await _repository.listMessages(conversationId);
      _messages = page.messages;
      _nextCursor = page.nextCursor;
      await _markVisibleAsRead();
    } on ApiException catch (e) {
      _lastError = e.message;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> loadMore() async {
    if (_loadingMore || _nextCursor == null) return;
    _loadingMore = true;
    notifyListeners();
    try {
      final page = await _repository.listMessages(
        conversationId,
        cursor: _nextCursor,
      );
      _messages = [...page.messages, ..._messages];
      _nextCursor = page.nextCursor;
    } on ApiException catch (e) {
      _lastError = e.message;
    } finally {
      _loadingMore = false;
      notifyListeners();
    }
  }

  Future<void> sendText(String body, {String? replyTo}) async {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return;
    try {
      final message = await _repository.sendText(
        conversationId: conversationId,
        body: trimmed,
        replyTo: replyTo,
      );
      _appendOrReplace(message);
    } on ApiException catch (e) {
      _lastError = e.message;
      notifyListeners();
    }
  }

  Future<void> sendAttachment({
    required String messageType,
    required List<int> bytes,
    required String filename,
    String? caption,
    int? durationSeconds,
  }) async {
    try {
      final message = await _repository.sendAttachment(
        conversationId: conversationId,
        messageType: messageType,
        bytes: bytes,
        filename: filename,
        caption: caption,
        durationSeconds: durationSeconds,
      );
      _appendOrReplace(message);
    } on ApiException catch (e) {
      _lastError = e.message;
      notifyListeners();
    }
  }

  Future<void> editMessage(String messageId, String newBody) async {
    try {
      final updated = await _repository.editMessage(
        messageId: messageId,
        body: newBody,
      );
      _appendOrReplace(updated);
    } on ApiException catch (e) {
      _lastError = e.message;
      notifyListeners();
    }
  }

  Future<void> deleteMessage(String messageId, {bool forMeOnly = false}) async {
    try {
      await _repository.deleteMessage(
        messageId: messageId,
        forMeOnly: forMeOnly,
      );
      if (forMeOnly) {
        _messages = _messages.where((m) => m.id != messageId).toList();
      } else {
        final index = _messages.indexWhere((m) => m.id == messageId);
        if (index != -1) {
          _messages = List.of(_messages)
            ..[index] = _messages[index].copyWith(isDeleted: true, body: '');
        }
      }
      notifyListeners();
    } on ApiException catch (e) {
      _lastError = e.message;
      notifyListeners();
    }
  }

  Future<void> react(String messageId, String emoji) async {
    try {
      final updated = await _repository.react(
        messageId: messageId,
        emoji: emoji,
      );
      _appendOrReplace(updated);
    } on ApiException catch (_) {
      // Non-critical: silently ignore reaction failures rather than
      // interrupting the chat with an error banner.
    }
  }

  Future<void> removeReaction(String messageId) async {
    try {
      final updated = await _repository.removeReaction(messageId: messageId);
      _appendOrReplace(updated);
    } on ApiException catch (_) {}
  }

  Future<ForwardResult> forward(
    String messageId,
    List<String> recipientUserIds,
  ) {
    return _repository.forwardMessage(
      messageId: messageId,
      recipientUserIds: recipientUserIds,
    );
  }

  void notifyTyping(bool isTyping) {
    _typingDebounce?.cancel();
    _socket.sendTyping(conversationId: conversationId, isTyping: isTyping);
    if (isTyping) {
      _typingDebounce = Timer(const Duration(seconds: 3), () {
        _socket.sendTyping(conversationId: conversationId, isTyping: false);
      });
    }
  }

  Future<void> _markVisibleAsRead() async {
    // The backend's `get_status` only reflects delivery/read state to
    // the *sender* (it's null on messages I received - see
    // MessageSerializer.get_status) so we can't filter "already read"
    // client-side; just mark every incoming message in the loaded
    // page as read whenever the thread is open/visible.
    final unreadIncoming = _messages
        .where((m) => !m.isMine)
        .map((m) => m.id)
        .toList();
    if (unreadIncoming.isEmpty) return;
    try {
      await _repository.markRead(conversationId: conversationId);
      _socket.markRead(
        conversationId: conversationId,
        messageIds: unreadIncoming,
      );
      _chatsProvider?.clearUnread(conversationId);
    } catch (_) {
      // Best-effort; the unread badge will correct itself on next refresh.
    }
  }

  void _appendOrReplace(ChatMessage message) {
    final index = _messages.indexWhere((m) => m.id == message.id);
    if (index == -1) {
      _messages = [..._messages, message];
    } else {
      _messages = List.of(_messages)..[index] = message;
    }
    notifyListeners();
  }

  void _onSocketEvent(ChatSocketEvent event) {
    final payload = event.payload;
    if (payload['conversation_id'] != null &&
        payload['conversation_id'] != conversationId) {
      // chat.typing/chat.status carry an explicit conversation_id;
      // ignore events for other conversations on this shared socket.
      if (event.type != 'chat.message' &&
          event.type != 'chat.message_edited' &&
          event.type != 'chat.message_reaction') {
        return;
      }
    }
    switch (event.type) {
      case 'chat.message':
        final message = ChatMessage.fromJson(payload);
        if (message.conversationId == conversationId) {
          _appendOrReplace(message);
          _markVisibleAsRead();
        }
        break;
      case 'chat.message_edited':
      case 'chat.reaction':
        final message = ChatMessage.fromJson(payload);
        if (message.conversationId == conversationId) _appendOrReplace(message);
        break;
      case 'chat.message_deleted':
        final messageId = payload['message_id']?.toString();
        if (messageId != null) {
          final index = _messages.indexWhere((m) => m.id == messageId);
          if (index != -1) {
            _messages = List.of(_messages)
              ..[index] = _messages[index].copyWith(isDeleted: true, body: '');
            notifyListeners();
          }
        }
        break;
      case 'chat.typing':
        final userId = payload['user_id']?.toString();
        final isTyping = payload['is_typing'] as bool? ?? false;
        if (userId != null) {
          if (isTyping) {
            _typingUserIds.add(userId);
          } else {
            _typingUserIds.remove(userId);
          }
          notifyListeners();
        }
        break;
      case 'chat.status':
        // Read/delivered receipts on messages I sent - reflected by
        // re-fetching the affected message's status via a light
        // refresh rather than a full reload.
        _refreshStatuses(payload);
        break;
      default:
        break;
    }
  }

  void _refreshStatuses(Map<String, dynamic> payload) {
    final messageIds = (payload['message_ids'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .toSet();
    if (messageIds.isEmpty) return;
    var changed = false;
    _messages = _messages.map((m) {
      if (messageIds.contains(m.id) && m.isMine) {
        changed = true;
        return m.copyWith(status: MessageDeliveryStatus.read);
      }
      return m;
    }).toList();
    if (changed) notifyListeners();
  }

  @override
  void dispose() {
    _typingDebounce?.cancel();
    _eventSubscription?.cancel();
    _socket.leaveConversation(conversationId);
    super.dispose();
  }
}
