import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../domain/conversation.dart';
import '../../domain/message_type.dart';
import 'chat_time_format.dart';

/// One row in the conversation list: avatar (+ online dot), name, last
/// message preview (adapted per message type - e.g. "📷 Photo" for an
/// image so the list never shows a raw empty body), timestamp, and an
/// unread-count badge.
class ConversationListTile extends StatelessWidget {
  const ConversationListTile({
    super.key,
    required this.conversation,
    required this.onTap,
  });

  final ChatConversation conversation;
  final VoidCallback onTap;

  String _previewText() {
    final last = conversation.lastMessage;
    if (last == null) return 'Say hello 👋';
    if (last.isDeleted) return 'This message was deleted';
    switch (last.messageType) {
      case ChatMessageType.image:
        return '📷 Photo';
      case ChatMessageType.video:
        return '🎥 Video';
      case ChatMessageType.document:
        return '📄 Document';
      case ChatMessageType.voiceNote:
        return '🎤 Voice note';
      case ChatMessageType.text:
        return last.body;
    }
  }

  @override
  Widget build(BuildContext context) {
    final other = conversation.otherParticipant;
    final hasUnread = conversation.unreadCount > 0;

    return ListTile(
      onTap: onTap,
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          CircleAvatar(
            radius: 26,
            backgroundColor: AppColors.primary.withValues(alpha: 0.15),
            backgroundImage: other?.avatarUrl != null
                ? NetworkImage(other!.avatarUrl!)
                : null,
            child: other?.avatarUrl == null
                ? Text(
                    (other?.nameForDisplay.isNotEmpty ?? false)
                        ? other!.nameForDisplay[0].toUpperCase()
                        : '?',
                    style: const TextStyle(
                      color: AppColors.primaryDark,
                      fontWeight: FontWeight.bold,
                    ),
                  )
                : null,
          ),
          if (other?.isOnline ?? false)
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: AppColors.secondary,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.surface, width: 2),
                ),
              ),
            ),
        ],
      ),
      title: Text(
        other?.nameForDisplay ?? 'Unknown user',
        style: TextStyle(
          fontWeight: hasUnread ? FontWeight.bold : FontWeight.w600,
        ),
      ),
      subtitle: Text(
        _previewText(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: hasUnread ? AppColors.textPrimary : AppColors.textSecondary,
          fontWeight: hasUnread ? FontWeight.w600 : FontWeight.normal,
        ),
      ),
      trailing: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            formatConversationTimestamp(conversation.lastMessageAt),
            style: TextStyle(
              fontSize: 12,
              color: hasUnread ? AppColors.primary : AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          if (hasUnread)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.primary,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                conversation.unreadCount > 99
                    ? '99+'
                    : '${conversation.unreadCount}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
