/// A single row from `GET /profiles/search/` - mirrors the backend's
/// `SearchResultSerializer` (apps/profiles/serializers.py). Used by the
/// "start a new chat" screen to find someone by username/display name.
class UserSearchResult {
  const UserSearchResult({
    required this.userId,
    required this.username,
    required this.displayName,
    this.avatarUrl,
  });

  final String userId;
  final String username;
  final String displayName;
  final String? avatarUrl;

  String get nameForDisplay => displayName.isNotEmpty ? displayName : username;

  factory UserSearchResult.fromJson(Map<String, dynamic> json) {
    return UserSearchResult(
      userId: json['user_id']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      displayName: json['display_name']?.toString() ?? '',
      avatarUrl: json['avatar_url'] as String?,
    );
  }
}
