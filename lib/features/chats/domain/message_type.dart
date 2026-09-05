/// Mirrors the backend's `MessageType` choices
/// (apps/messaging/models.py) - the wire value (`value`) is what's sent
/// to/received from the API; never rely on the enum's Dart name.
enum ChatMessageType {
  text,
  image,
  video,
  document,
  voiceNote;

  String get value {
    switch (this) {
      case ChatMessageType.text:
        return 'text';
      case ChatMessageType.image:
        return 'image';
      case ChatMessageType.video:
        return 'video';
      case ChatMessageType.document:
        return 'document';
      case ChatMessageType.voiceNote:
        return 'voice_note';
    }
  }

  static ChatMessageType fromValue(String? value) {
    switch (value) {
      case 'image':
        return ChatMessageType.image;
      case 'video':
        return ChatMessageType.video;
      case 'document':
        return ChatMessageType.document;
      case 'voice_note':
        return ChatMessageType.voiceNote;
      case 'text':
      default:
        return ChatMessageType.text;
    }
  }
}

/// Delivery/read status as seen by the sender - mirrors
/// `MessageSerializer.get_status` on the backend. `null` means "not
/// applicable" (the viewer isn't the sender of this message).
enum MessageDeliveryStatus {
  sent,
  delivered,
  read;

  static MessageDeliveryStatus? fromValue(String? value) {
    switch (value) {
      case 'sent':
        return MessageDeliveryStatus.sent;
      case 'delivered':
        return MessageDeliveryStatus.delivered;
      case 'read':
        return MessageDeliveryStatus.read;
      default:
        return null;
    }
  }
}
