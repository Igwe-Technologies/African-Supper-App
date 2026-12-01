import 'package:flutter/foundation.dart';

import '../../../core/network/api_client.dart';
import 'chat_repository.dart';
import 'chat_socket_service.dart';
import '../domain/conversation.dart';
import '../domain/message.dart';

/// App-wide state for the conversation list + the shared WebSocket
/// connection, exposed via [Provider]/[ChangeNotifier] the same way
/// [AuthProvider] exposes auth state.
///
/// Owns exactly one [ChatSocketService] connection for the whole app
/// (per the backend's "one socket per user" design - see
/// apps.messaging.consumers.MessagingConsumer) - individual chat
/// screens join/leave specific conversation groups on that shared
/// connection rather than opening their own sockets.
class ChatsProvider extends ChangeNotifier {
  /// [socket] is a test-only injection seam: widget tests that need a
  /// [ChatsProvider] in the tree (e.g. because [ChatsTab] reads one) but
  /// have no real WebSocket server to talk to should pass a
  /// `ChatSocketService(accessTokenProvider: ..., enabled: false)`
  /// instance here instead of letting one be constructed automatically -
  /// otherwise `start()` would attempt a real connection and leave a
  /// pending reconnect [Timer] behind, which `flutter test` fails on.
  ChatsProvider({
    required ApiClient apiClient,
    ChatRepository? repository,
    ChatSocketService? socket,
  }) : _apiClient = apiClient,
       _repository = repository ?? ChatRepository(apiClient) {
    _socket =
        socket ??
        ChatSocketService(
          accessTokenProvider: () => _apiClient.accessToken ?? '',
        );
    _socket.events.listen(_onSocketEvent);
  }

  final ApiClient _apiClient;
  final ChatRepository _repository;
  late final ChatSocketService _socket;

  ChatRepository get repository => _repository;
  ChatSocketService get socket => _socket;

  List<ChatConversation> _conversations = [];
  bool _loading = false;
  String? _lastError;

  List<ChatConversation> get conversations => _conversations;
  bool get loading => _loading;
  String? get lastError => _lastError;

  int get totalUnreadCount =>
      _conversations.fold(0, (sum, c) => sum + c.unreadCount);

  /// Call once the user is authenticated (e.g. from the chats tab's
  /// `initState`, mirroring `ProfileTab`'s `refreshCurrentUser`
  /// pattern) - opens the shared socket and loads the initial list.
  Future<void> start() async {
    _socket.connect();
    await refresh();
  }

  Future<void> refresh() async {
    _loading = true;
    _lastError = null;
    notifyListeners();
    try {
      _conversations = await _repository.listConversations();
    } on ApiException catch (e) {
      _lastError = e.message;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<ChatConversation> openConversationWithUser(String userId) async {
    final conversation = await _repository.openConversationWithUser(userId);
    _upsertConversation(conversation);
    return conversation;
  }

  void _onSocketEvent(ChatSocketEvent event) {
    switch (event.type) {
      case 'chat.message':
        _handleIncomingMessage(event.payload);
        break;
      case 'chat.presence':
        _handlePresenceUpdate(event.payload);
        break;
      default:
        // message_edited/deleted/reaction/status/typing are handled by
        // the open ChatThreadController, not the conversation list.
        break;
    }
  }

  void _handleIncomingMessage(Map<String, dynamic> payload) {
    final message = ChatMessage.fromJson(payload);
    final index = _conversations.indexWhere(
      (c) => c.id == message.conversationId,
    );
    if (index == -1) {
      // A brand-new conversation we don't know about yet (e.g. someone
      // just messaged us for the first time) - refresh from the server
      // rather than guessing at the missing participant/unread fields.
      refresh();
      return;
    }
    final existing = _conversations[index];
    final updated = existing.copyWith(
      lastMessage: message,
      lastMessageAt: message.createdAt,
      unreadCount: message.isMine
          ? existing.unreadCount
          : existing.unreadCount + 1,
    );
    _conversations = List.of(_conversations)..[index] = updated;
    _resort();
    notifyListeners();
  }

  void _handlePresenceUpdate(Map<String, dynamic> payload) {
    final userId = payload['user_id']?.toString();
    final isOnline = payload['is_online'] as bool? ?? false;
    if (userId == null) return;
    var changed = false;
    final updated = _conversations.map((c) {
      if (c.otherParticipant?.userId == userId &&
          c.otherParticipant!.isOnline != isOnline) {
        changed = true;
        return ChatConversation(
          id: c.id,
          otherParticipant: c.otherParticipant!.copyWith(isOnline: isOnline),
          lastMessage: c.lastMessage,
          unreadCount: c.unreadCount,
          lastMessageAt: c.lastMessageAt,
          createdAt: c.createdAt,
        );
      }
      return c;
    }).toList();
    if (changed) {
      _conversations = updated;
      notifyListeners();
    }
  }

  /// Called by an open chat thread once it marks messages as read, so
  /// the conversation list's unread badge clears immediately without
  /// waiting for a full [refresh].
  void clearUnread(String conversationId) {
    final index = _conversations.indexWhere((c) => c.id == conversationId);
    if (index == -1) return;
    _conversations = List.of(_conversations)
      ..[index] = _conversations[index].copyWith(unreadCount: 0);
    notifyListeners();
  }

  void _upsertConversation(ChatConversation conversation) {
    final index = _conversations.indexWhere((c) => c.id == conversation.id);
    if (index == -1) {
      _conversations = [conversation, ..._conversations];
    } else {
      _conversations = List.of(_conversations)..[index] = conversation;
    }
    _resort();
    notifyListeners();
  }

  void _resort() {
    _conversations.sort((a, b) {
      final aTime = a.lastMessageAt ?? a.createdAt;
      final bTime = b.lastMessageAt ?? b.createdAt;
      return bTime.compareTo(aTime);
    });
  }

  @override
  void dispose() {
    _socket.dispose();
    super.dispose();
  }
}
