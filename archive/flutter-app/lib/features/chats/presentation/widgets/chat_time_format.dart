import 'package:intl/intl.dart';

/// Shared timestamp formatting for chat UI - conversation list previews
/// and message bubble timestamps both need "smart" relative formatting
/// (today -> time only, this week -> weekday, older -> date).
String formatConversationTimestamp(DateTime? timestamp) {
  if (timestamp == null) return '';
  final local = timestamp.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final target = DateTime(local.year, local.month, local.day);
  final daysDiff = today.difference(target).inDays;

  if (daysDiff == 0) return DateFormat('h:mm a').format(local);
  if (daysDiff == 1) return 'Yesterday';
  if (daysDiff < 7) return DateFormat('EEEE').format(local);
  return DateFormat('d/M/yy').format(local);
}

String formatBubbleTime(DateTime timestamp) =>
    DateFormat('h:mm a').format(timestamp.toLocal());

/// Groups messages by calendar day for date-separator headers in the
/// message list, e.g. "Today", "Yesterday", "3 September 2025".
String formatDaySeparator(DateTime timestamp) {
  final local = timestamp.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final target = DateTime(local.year, local.month, local.day);
  final daysDiff = today.difference(target).inDays;

  if (daysDiff == 0) return 'Today';
  if (daysDiff == 1) return 'Yesterday';
  return DateFormat('d MMMM y').format(local);
}
