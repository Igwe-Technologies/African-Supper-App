import 'chat_participant.dart';
import 'message.dart';

/// A 1:1 conversation - mirrors the backend's `ConversationSerializer`
/// (apps/messaging/serializers.py).
class ChatConversation {
  const ChatConversation({
    required this.id,
    this.otherParticipant,
    this.lastMessage,
    required this.unreadCount,
    this.lastMessageAt,
    required this.createdAt,
  });

  final String id;
  final ChatParticipant? otherParticipant;
  final ChatMessage? lastMessage;
  final int unreadCount;
  final DateTime? lastMessageAt;
  final DateTime createdAt;

  factory ChatConversation.fromJson(Map<String, dynamic> json) {
    return ChatConversation(
      id: json['id']?.toString() ?? '',
      otherParticipant: json['other_participant'] != null
          ? ChatParticipant.fromJson(
              json['other_participant'] as Map<String, dynamic>,
            )
          : null,
      lastMessage: json['last_message'] != null
          ? ChatMessage.fromJson(json['last_message'] as Map<String, dynamic>)
          : null,
      unreadCount: json['unread_count'] is int
          ? json['unread_count'] as int
          : int.tryParse('${json['unread_count']}') ?? 0,
      lastMessageAt: json['last_message_at'] != null
          ? DateTime.tryParse(json['last_message_at'].toString())
          : null,
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }

  ChatConversation copyWith({
    ChatMessage? lastMessage,
    int? unreadCount,
    DateTime? lastMessageAt,
  }) {
    return ChatConversation(
      id: id,
      otherParticipant: otherParticipant,
      lastMessage: lastMessage ?? this.lastMessage,
      unreadCount: unreadCount ?? this.unreadCount,
      lastMessageAt: lastMessageAt ?? this.lastMessageAt,
      createdAt: createdAt,
    );
  }
}
