import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../domain/message.dart';
import '../../domain/message_type.dart';
import 'chat_time_format.dart';

/// Renders a single [ChatMessage] as a chat bubble: text/image/video/
/// document/voice-note content, reply-preview strip, reactions row,
/// edited/deleted state, and (for my own messages) a delivery tick.
///
/// Long-press triggers [onLongPress] (the thread screen shows a
/// reply/edit/delete/forward/react action sheet) rather than handling
/// actions itself, keeping this widget purely presentational.
class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.onLongPress,
    this.onAttachmentTap,
  });

  final ChatMessage message;
  final VoidCallback onLongPress;
  final VoidCallback? onAttachmentTap;

  @override
  Widget build(BuildContext context) {
    final isMine = message.isMine;
    final bubbleColor = isMine ? AppColors.primary : AppColors.surface;
    final textColor = isMine ? Colors.white : AppColors.textPrimary;

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: message.isDeleted ? null : onLongPress,
        child: Container(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.75,
          ),
          margin: const EdgeInsets.symmetric(vertical: 3, horizontal: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: bubbleColor,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
              bottomLeft: Radius.circular(isMine ? 16 : 4),
              bottomRight: Radius.circular(isMine ? 4 : 16),
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x14000000),
                blurRadius: 3,
                offset: Offset(0, 1),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (message.forwardedFrom != null && !message.isDeleted)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.forward,
                        size: 13,
                        color: textColor.withValues(alpha: 0.7),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Forwarded',
                        style: TextStyle(
                          fontSize: 12,
                          fontStyle: FontStyle.italic,
                          color: textColor.withValues(alpha: 0.7),
                        ),
                      ),
                    ],
                  ),
                ),
              if (message.replyTo != null && !message.isDeleted)
                _ReplyPreviewStrip(message: message, isMine: isMine),
              _buildContent(context, isMine, textColor),
              const SizedBox(height: 2),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (message.isEdited && !message.isDeleted)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Text(
                        'edited',
                        style: TextStyle(
                          fontSize: 11,
                          color: textColor.withValues(alpha: 0.65),
                        ),
                      ),
                    ),
                  Text(
                    formatBubbleTime(message.createdAt),
                    style: TextStyle(
                      fontSize: 11,
                      color: textColor.withValues(alpha: 0.65),
                    ),
                  ),
                  if (isMine && !message.isDeleted) ...[
                    const SizedBox(width: 4),
                    Icon(
                      _statusIcon(),
                      size: 14,
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                  ],
                ],
              ),
              if (message.reactions.isNotEmpty) _ReactionsRow(message: message),
            ],
          ),
        ),
      ),
    );
  }

  IconData _statusIcon() {
    switch (message.status) {
      case MessageDeliveryStatus.read:
        return Icons.done_all;
      case MessageDeliveryStatus.delivered:
        return Icons.done_all;
      case MessageDeliveryStatus.sent:
      default:
        return Icons.done;
    }
  }

  Widget _buildContent(BuildContext context, bool isMine, Color textColor) {
    if (message.isDeleted) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.block, size: 14, color: textColor.withValues(alpha: 0.6)),
          const SizedBox(width: 6),
          Text(
            'This message was deleted',
            style: TextStyle(
              fontStyle: FontStyle.italic,
              color: textColor.withValues(alpha: 0.6),
            ),
          ),
        ],
      );
    }

    switch (message.messageType) {
      case ChatMessageType.image:
        return _ImageContent(
          message: message,
          textColor: textColor,
          onTap: onAttachmentTap,
        );
      case ChatMessageType.video:
        return _FileContent(
          icon: Icons.videocam,
          label: message.attachment?.fileName ?? 'Video',
          textColor: textColor,
          onTap: onAttachmentTap,
        );
      case ChatMessageType.document:
        return _FileContent(
          icon: Icons.insert_drive_file,
          label: message.attachment?.fileName ?? 'Document',
          textColor: textColor,
          onTap: onAttachmentTap,
        );
      case ChatMessageType.voiceNote:
        return _VoiceNoteContent(
          message: message,
          textColor: textColor,
          onTap: onAttachmentTap,
        );
      case ChatMessageType.text:
        return Text(
          message.body,
          style: TextStyle(color: textColor, fontSize: 15),
        );
    }
  }
}

class _ReplyPreviewStrip extends StatelessWidget {
  const _ReplyPreviewStrip({required this.message, required this.isMine});

  final ChatMessage message;
  final bool isMine;

  @override
  Widget build(BuildContext context) {
    final reply = message.replyTo!;
    final borderColor = isMine ? Colors.white70 : AppColors.primary;
    final textColor = isMine ? Colors.white70 : AppColors.textSecondary;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: borderColor, width: 3)),
        color: (isMine ? Colors.white : AppColors.primary).withValues(
          alpha: 0.08,
        ),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        reply.deleted
            ? 'Original message deleted'
            : (reply.body?.isNotEmpty ?? false)
            ? reply.body!
            : reply.messageType ?? '',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: textColor),
      ),
    );
  }
}

class _ReactionsRow extends StatelessWidget {
  const _ReactionsRow({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        spacing: 4,
        children: message.reactions.map((r) {
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
              border: r.reactedByMe
                  ? Border.all(color: AppColors.primary, width: 1)
                  : null,
            ),
            child: Text(
              '${r.emoji} ${r.count}',
              style: const TextStyle(fontSize: 11),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _ImageContent extends StatelessWidget {
  const _ImageContent({
    required this.message,
    required this.textColor,
    this.onTap,
  });

  final ChatMessage message;
  final Color textColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final attachment = message.attachment;
    // Low-bandwidth-first: render the small thumbnail if available,
    // falling back to the full file only when no thumbnail exists.
    final previewUrl = attachment?.thumbnailUrl ?? attachment?.fileUrl;
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (previewUrl != null)
              ConstrainedBox(
                constraints: const BoxConstraints(
                  maxHeight: 220,
                  maxWidth: 220,
                ),
                child: Image.network(
                  previewUrl,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Container(
                    width: 160,
                    height: 120,
                    color: Colors.black12,
                    child: const Icon(Icons.broken_image),
                  ),
                ),
              ),
            if (message.body.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(message.body, style: TextStyle(color: textColor)),
              ),
          ],
        ),
      ),
    );
  }
}

class _FileContent extends StatelessWidget {
  const _FileContent({
    required this.icon,
    required this.label,
    required this.textColor,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final Color textColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: textColor),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 160),
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: textColor),
            ),
          ),
        ],
      ),
    );
  }
}

class _VoiceNoteContent extends StatefulWidget {
  const _VoiceNoteContent({
    required this.message,
    required this.textColor,
    this.onTap,
  });

  final ChatMessage message;
  final Color textColor;
  final VoidCallback? onTap;

  @override
  State<_VoiceNoteContent> createState() => _VoiceNoteContentState();
}

class _VoiceNoteContentState extends State<_VoiceNoteContent> {
  final _player = AudioPlayer();
  PlayerState _state = PlayerState.stopped;
  Duration _position = Duration.zero;
  Duration? _totalDuration;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;

  @override
  void initState() {
    super.initState();
    _stateSub = _player.onPlayerStateChanged.listen((s) {
      if (mounted) setState(() => _state = s);
    });
    _positionSub = _player.onPositionChanged.listen((p) {
      if (mounted) setState(() => _position = p);
    });
    _durationSub = _player.onDurationChanged.listen((d) {
      if (mounted) setState(() => _totalDuration = d);
    });
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _togglePlayback() async {
    final url = widget.message.attachment?.fileUrl;
    if (url == null || url.isEmpty) return;
    if (_state == PlayerState.playing) {
      await _player.pause();
    } else if (_state == PlayerState.paused) {
      await _player.resume();
    } else {
      await _player.play(UrlSource(url));
    }
  }

  @override
  Widget build(BuildContext context) {
    final fallbackDuration = widget.message.attachment?.durationSeconds ?? 0;
    final shownDuration = _state == PlayerState.stopped
        ? Duration(seconds: fallbackDuration)
        : (_totalDuration ?? Duration(seconds: fallbackDuration)) - _position;
    final displaySeconds = shownDuration.inSeconds.clamp(
      0,
      1 << 30,
    );
    final minutes = displaySeconds ~/ 60;
    final seconds = displaySeconds % 60;
    return InkWell(
      onTap: _togglePlayback,
      borderRadius: BorderRadius.circular(20),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            _state == PlayerState.playing
                ? Icons.pause_circle_filled
                : Icons.play_circle_fill,
            color: widget.textColor,
            size: 28,
          ),
          const SizedBox(width: 8),
          Text(
            '$minutes:${seconds.toString().padLeft(2, '0')}',
            style: TextStyle(color: widget.textColor, fontSize: 13),
          ),
        ],
      ),
    );
  }
}
