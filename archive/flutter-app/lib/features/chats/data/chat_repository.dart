import '../../../core/network/api_client.dart';
import '../domain/conversation.dart';
import '../domain/message.dart';
import '../domain/user_search_result.dart';

/// Data layer wrapping every `/messaging/*` backend endpoint (apps.
/// messaging.urls). This is the ONLY place that should know these URL
/// paths - screens/providers call through here, matching the pattern
/// established by AuthRepository.
///
/// Real-time delivery/typing/presence is handled separately by
/// [ChatSocketService]; this repository covers history load, sending
/// (text + attachments), edit/delete/forward/react, and search - all
/// of which also work over plain HTTP so the UI still functions if the
/// socket is momentarily disconnected.
class ChatRepository {
  ChatRepository(this._apiClient);

  final ApiClient _apiClient;

  // ---------------------------------------------------------------------
  // Conversations
  // ---------------------------------------------------------------------
  Future<List<ChatConversation>> listConversations() async {
    final result = await _apiClient.get('messaging/conversations/');
    return (result as List)
        .map((e) => ChatConversation.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<ChatConversation> openConversationWithUser(String userId) async {
    final result = await _apiClient.post(
      'messaging/conversations/',
      body: {'user_id': userId},
    );
    return ChatConversation.fromJson(result as Map<String, dynamic>);
  }

  Future<ChatConversation> getConversation(String conversationId) async {
    final result = await _apiClient.get(
      'messaging/conversations/$conversationId/',
    );
    return ChatConversation.fromJson(result as Map<String, dynamic>);
  }

  // ---------------------------------------------------------------------
  // Messages
  // ---------------------------------------------------------------------

  /// Returns messages oldest-to-newest for the page fetched. Pass
  /// [cursor] (from a previous call's returned cursor) to load older
  /// history further back.
  Future<MessagePage> listMessages(
    String conversationId, {
    String? cursor,
  }) async {
    final result = await _apiClient.get(
      'messaging/conversations/$conversationId/messages/',
      query: cursor != null ? {'cursor': cursor} : null,
    );
    final data = result as Map<String, dynamic>;
    final messages = (data['results'] as List)
        .map((e) => ChatMessage.fromJson(e as Map<String, dynamic>))
        .toList();
    return MessagePage(
      messages: messages,
      nextCursor: _extractCursor(data['next'] as String?),
    );
  }

  Future<ChatMessage> sendText({
    required String conversationId,
    required String body,
    String? replyTo,
  }) async {
    final result = await _apiClient.post(
      'messaging/conversations/$conversationId/messages/',
      body: {
        'message_type': 'text',
        'body': body,
        if (replyTo != null) 'reply_to': replyTo,
      },
    );
    return ChatMessage.fromJson(result as Map<String, dynamic>);
  }

  Future<ChatMessage> sendAttachment({
    required String conversationId,
    required String messageType,
    required List<int> bytes,
    required String filename,
    String? caption,
    String? replyTo,
    int? durationSeconds,
  }) async {
    final result = await _apiClient.uploadFile(
      'messaging/conversations/$conversationId/messages/attachment/',
      fieldName: 'file',
      bytes: bytes,
      filename: filename,
      fields: {
        'message_type': messageType,
        if (caption != null && caption.isNotEmpty) 'body': caption,
        if (replyTo != null) 'reply_to': replyTo,
        if (durationSeconds != null)
          'duration_seconds': durationSeconds.toString(),
      },
    );
    return ChatMessage.fromJson(result as Map<String, dynamic>);
  }

  Future<ChatMessage> editMessage({
    required String messageId,
    required String body,
  }) async {
    final result = await _apiClient.patch(
      'messaging/messages/$messageId/',
      body: {'body': body},
    );
    return ChatMessage.fromJson(result as Map<String, dynamic>);
  }

  Future<void> deleteMessage({
    required String messageId,
    bool forMeOnly = false,
  }) async {
    await _apiClient.delete(
      'messaging/messages/$messageId/',
      body: forMeOnly ? {'for_me': true} : null,
    );
  }

  Future<ChatMessage> replyToMessage({
    required String messageId,
    required String body,
  }) async {
    final result = await _apiClient.post(
      'messaging/messages/$messageId/reply/',
      body: {'message_type': 'text', 'body': body},
    );
    return ChatMessage.fromJson(result as Map<String, dynamic>);
  }

  Future<ForwardResult> forwardMessage({
    required String messageId,
    required List<String> recipientUserIds,
  }) async {
    final result = await _apiClient.post(
      'messaging/messages/$messageId/forward/',
      body: {'recipient_user_ids': recipientUserIds},
    );
    final data = result as Map<String, dynamic>;
    return ForwardResult(
      forwarded: (data['forwarded'] as List)
          .map((e) => ChatMessage.fromJson(e as Map<String, dynamic>))
          .toList(),
      errors: (data['errors'] as List).cast<Map<String, dynamic>>(),
    );
  }

  Future<ChatMessage> react({
    required String messageId,
    required String emoji,
  }) async {
    final result = await _apiClient.post(
      'messaging/messages/$messageId/reactions/',
      body: {'emoji': emoji},
    );
    return ChatMessage.fromJson(result as Map<String, dynamic>);
  }

  Future<ChatMessage> removeReaction({required String messageId}) async {
    final result = await _apiClient.delete(
      'messaging/messages/$messageId/reactions/',
    );
    return ChatMessage.fromJson(result as Map<String, dynamic>);
  }

  Future<List<String>> markRead({required String conversationId}) async {
    final result = await _apiClient.post(
      'messaging/conversations/$conversationId/read/',
    );
    final data = result as Map<String, dynamic>;
    return (data['marked_read'] as List).map((e) => e.toString()).toList();
  }

  Future<List<ChatMessage>> search({
    required String query,
    String? conversationId,
  }) async {
    final result = await _apiClient.get(
      'messaging/search/',
      query: {
        'q': query,
        if (conversationId != null) 'conversation_id': conversationId,
      },
    );
    return (result as List)
        .map((e) => ChatMessage.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  // ---------------------------------------------------------------------
  // People search (for starting a new chat) - apps.profiles.urls, not
  // apps.messaging, but naturally belongs to the "start a chat" flow.
  // ---------------------------------------------------------------------
  Future<List<UserSearchResult>> searchUsers(String query) async {
    final result = await _apiClient.get(
      'profiles/search/',
      query: {'q': query},
    );
    final data = result as Map<String, dynamic>;
    return (data['results'] as List)
        .map((e) => UserSearchResult.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// DRF's `CursorPagination.get_next_link()` returns a full URL (with
  /// the current API's scheme/host); only the `cursor` query parameter
  /// is meaningful to the next request through [ApiClient], which
  /// always re-derives the correct base URL itself.
  String? _extractCursor(String? nextUrl) {
    if (nextUrl == null) return null;
    try {
      return Uri.parse(nextUrl).queryParameters['cursor'];
    } catch (_) {
      return null;
    }
  }
}

class MessagePage {
  const MessagePage({required this.messages, this.nextCursor});

  final List<ChatMessage> messages;
  final String? nextCursor;

  bool get hasMore => nextCursor != null;
}

class ForwardResult {
  const ForwardResult({required this.forwarded, required this.errors});

  final List<ChatMessage> forwarded;
  final List<Map<String, dynamic>> errors;
}
