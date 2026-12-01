import 'attachment.dart';
import 'chat_participant.dart';
import 'message_type.dart';
import 'reaction.dart';

/// A single chat message - mirrors the backend's `MessageSerializer`
/// (apps/messaging/serializers.py) exactly, including field names
/// once decoded from snake_case JSON.
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.conversationId,
    required this.sender,
    required this.messageType,
    required this.body,
    this.attachment,
    this.replyTo,
    this.forwardedFrom,
    required this.reactions,
    this.status,
    required this.isMine,
    required this.isDeleted,
    this.editedAt,
    required this.createdAt,
  });

  final String id;
  final String conversationId;
  final ChatParticipant sender;
  final ChatMessageType messageType;
  final String body;
  final ChatAttachment? attachment;
  final ReplyPreview? replyTo;
  final String? forwardedFrom;
  final List<MessageReactionSummary> reactions;
  final MessageDeliveryStatus? status;
  final bool isMine;
  final bool isDeleted;
  final DateTime? editedAt;
  final DateTime createdAt;

  bool get isEdited => editedAt != null;

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    return ChatMessage(
      id: json['id']?.toString() ?? '',
      conversationId: json['conversation']?.toString() ?? '',
      sender: ChatParticipant.fromJson(json['sender'] as Map<String, dynamic>),
      messageType: ChatMessageType.fromValue(json['message_type'] as String?),
      body: json['body']?.toString() ?? '',
      attachment: json['attachment'] != null
          ? ChatAttachment.fromJson(json['attachment'] as Map<String, dynamic>)
          : null,
      replyTo: json['reply_to'] != null
          ? ReplyPreview.fromJson(json['reply_to'] as Map<String, dynamic>)
          : null,
      forwardedFrom: json['forwarded_from']?.toString(),
      reactions: (json['reactions'] as List<dynamic>? ?? [])
          .map(
            (e) => MessageReactionSummary.fromJson(e as Map<String, dynamic>),
          )
          .toList(),
      status: MessageDeliveryStatus.fromValue(json['status'] as String?),
      isMine: json['is_mine'] as bool? ?? false,
      isDeleted: json['is_deleted'] as bool? ?? false,
      editedAt: json['edited_at'] != null
          ? DateTime.tryParse(json['edited_at'].toString())
          : null,
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }

  ChatMessage copyWith({
    String? body,
    List<MessageReactionSummary>? reactions,
    MessageDeliveryStatus? status,
    bool? isDeleted,
    DateTime? editedAt,
  }) {
    return ChatMessage(
      id: id,
      conversationId: conversationId,
      sender: sender,
      messageType: messageType,
      body: body ?? this.body,
      attachment: attachment,
      replyTo: replyTo,
      forwardedFrom: forwardedFrom,
      reactions: reactions ?? this.reactions,
      status: status ?? this.status,
      isMine: isMine,
      isDeleted: isDeleted ?? this.isDeleted,
      editedAt: editedAt ?? this.editedAt,
      createdAt: createdAt,
    );
  }
}
