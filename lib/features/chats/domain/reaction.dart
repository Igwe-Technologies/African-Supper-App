/// One emoji's aggregated reaction count on a message - mirrors the
/// backend's `ReactionSummarySerializer` (grouped-by-emoji shape, not a
/// flat per-user list, since that's what a chat bubble UI ("👍 3")
/// actually needs).
class MessageReactionSummary {
  const MessageReactionSummary({
    required this.emoji,
    required this.count,
    required this.reactedByMe,
  });

  final String emoji;
  final int count;
  final bool reactedByMe;

  factory MessageReactionSummary.fromJson(Map<String, dynamic> json) {
    return MessageReactionSummary(
      emoji: json['emoji']?.toString() ?? '',
      count: json['count'] is int
          ? json['count'] as int
          : int.tryParse('${json['count']}') ?? 0,
      reactedByMe: json['reacted_by_me'] as bool? ?? false,
    );
  }
}

/// A lightweight snapshot of the message being replied to - mirrors
/// the backend's `MessageSerializer.get_reply_to` shape, which is
/// either `null`, `{"id", "deleted": true}`, or the full snippet below.
class ReplyPreview {
  const ReplyPreview({
    required this.id,
    required this.deleted,
    this.body,
    this.messageType,
    this.senderId,
  });

  final String id;
  final bool deleted;
  final String? body;
  final String? messageType;
  final String? senderId;

  factory ReplyPreview.fromJson(Map<String, dynamic> json) {
    return ReplyPreview(
      id: json['id']?.toString() ?? '',
      deleted: json['deleted'] as bool? ?? false,
      body: json['body'] as String?,
      messageType: json['message_type'] as String?,
      senderId: json['sender_id']?.toString(),
    );
  }
}
