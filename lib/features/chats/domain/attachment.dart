/// Media attached to a [Message] - mirrors the backend's
/// `AttachmentSerializer` (apps/messaging/serializers.py).
///
/// `thumbnailUrl` (when present) is a small preview generated at
/// upload time for images - the chat UI should render this first and
/// only fetch [fileUrl] lazily (on tap / full-screen view), per the
/// product's low-bandwidth-first requirement.
class ChatAttachment {
  const ChatAttachment({
    required this.id,
    required this.fileUrl,
    this.thumbnailUrl,
    required this.contentType,
    required this.fileSize,
    required this.fileName,
    this.width,
    this.height,
    this.durationSeconds,
  });

  final String id;
  final String fileUrl;
  final String? thumbnailUrl;
  final String contentType;
  final int fileSize;
  final String fileName;
  final int? width;
  final int? height;
  final int? durationSeconds;

  factory ChatAttachment.fromJson(Map<String, dynamic> json) {
    return ChatAttachment(
      id: json['id']?.toString() ?? '',
      fileUrl: json['file_url']?.toString() ?? '',
      thumbnailUrl: json['thumbnail_url'] as String?,
      contentType: json['content_type']?.toString() ?? '',
      fileSize: json['file_size'] is int
          ? json['file_size'] as int
          : int.tryParse(json['file_size']?.toString() ?? '') ?? 0,
      fileName: json['file_name']?.toString() ?? '',
      width: json['width'] as int?,
      height: json['height'] as int?,
      durationSeconds: json['duration_seconds'] as int?,
    );
  }
}
