/// Minimal public snapshot of a chat participant - mirrors the
/// backend's `_ParticipantSerializer` (apps/messaging/serializers.py).
/// Deliberately smaller than `apps.profiles`' full public profile:
/// just enough for a chat bubble/header (who, avatar, online dot).
class ChatParticipant {
  const ChatParticipant({
    required this.userId,
    required this.username,
    required this.displayName,
    this.avatarUrl,
    required this.isOnline,
  });

  final String userId;
  final String username;
  final String displayName;
  final String? avatarUrl;
  final bool isOnline;

  String get nameForDisplay => displayName.isNotEmpty ? displayName : username;

  factory ChatParticipant.fromJson(Map<String, dynamic> json) {
    return ChatParticipant(
      userId: json['user_id']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      displayName: json['display_name']?.toString() ?? '',
      avatarUrl: json['avatar_url'] as String?,
      isOnline: json['is_online'] as bool? ?? false,
    );
  }

  ChatParticipant copyWith({bool? isOnline}) {
    return ChatParticipant(
      userId: userId,
      username: username,
      displayName: displayName,
      avatarUrl: avatarUrl,
      isOnline: isOnline ?? this.isOnline,
    );
  }
}
