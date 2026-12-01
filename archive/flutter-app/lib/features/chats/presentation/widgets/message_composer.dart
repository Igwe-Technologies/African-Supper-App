import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../data/voice_note_recorder.dart';
import '../../domain/message.dart';

/// Text input + send button + attachment picker + voice-note recorder,
/// with an optional "replying to ..." strip shown above the input when
/// [replyTarget] is set. Keeps all send/attach plumbing in the parent
/// screen (via callbacks) so this widget stays purely about capturing
/// input.
class MessageComposer extends StatefulWidget {
  const MessageComposer({
    super.key,
    required this.onSendText,
    required this.onAttachPressed,
    required this.onTypingChanged,
    required this.onSendVoiceNote,
    this.replyTarget,
    this.onCancelReply,
  });

  final ValueChanged<String> onSendText;
  final VoidCallback onAttachPressed;
  final ValueChanged<bool> onTypingChanged;

  /// Called with the recorded audio bytes, duration (seconds) and a
  /// generated filename once the user stops a voice-note recording.
  final void Function(VoiceNoteRecording recording) onSendVoiceNote;
  final ChatMessage? replyTarget;
  final VoidCallback? onCancelReply;

  @override
  State<MessageComposer> createState() => _MessageComposerState();
}

class _MessageComposerState extends State<MessageComposer> {
  final _controller = TextEditingController();
  bool _wasTyping = false;

  late final VoiceNoteRecorder _voiceRecorder;
  bool _isRecording = false;
  Duration _recordingElapsed = Duration.zero;
  Timer? _recordingTicker;
  String? _recordingError;

  @override
  void initState() {
    super.initState();
    _voiceRecorder = VoiceNoteRecorder();
  }

  @override
  void dispose() {
    _controller.dispose();
    _recordingTicker?.cancel();
    _voiceRecorder.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    final isTyping = value.trim().isNotEmpty;
    if (isTyping != _wasTyping) {
      _wasTyping = isTyping;
      widget.onTypingChanged(isTyping);
    }
  }

  void _send() {
    final text = _controller.text;
    if (text.trim().isEmpty) return;
    widget.onSendText(text);
    _controller.clear();
    if (_wasTyping) {
      _wasTyping = false;
      widget.onTypingChanged(false);
    }
  }

  Future<void> _startRecording() async {
    setState(() => _recordingError = null);
    final started = await _voiceRecorder.startRecording();
    if (!started) {
      if (!mounted) return;
      setState(
        () => _recordingError = 'Microphone permission is required to record a voice note.',
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _isRecording = true;
      _recordingElapsed = Duration.zero;
    });
    _recordingTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _recordingElapsed += const Duration(seconds: 1));
    });
  }

  Future<void> _stopAndSendRecording() async {
    _recordingTicker?.cancel();
    _recordingTicker = null;
    final recording = await _voiceRecorder.stopRecording();
    if (!mounted) return;
    setState(() => _isRecording = false);
    if (recording != null) {
      widget.onSendVoiceNote(recording);
    }
  }

  Future<void> _cancelRecording() async {
    _recordingTicker?.cancel();
    _recordingTicker = null;
    await _voiceRecorder.cancelRecording();
    if (!mounted) return;
    setState(() => _isRecording = false);
  }

  String _formatElapsed(Duration d) {
    final minutes = d.inMinutes;
    final seconds = d.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: Color(0x14000000))),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_recordingError != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: Text(
                  _recordingError!,
                  style: const TextStyle(
                    color: AppColors.danger,
                    fontSize: 12,
                  ),
                ),
              ),
            if (widget.replyTarget != null && !_isRecording)
              _ReplyBar(
                target: widget.replyTarget!,
                onCancel: widget.onCancelReply,
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: _isRecording ? _buildRecordingRow() : _buildComposerRow(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecordingRow() {
    return Row(
      children: [
        IconButton(
          icon: const Icon(Icons.delete_outline, color: AppColors.danger),
          tooltip: 'Cancel recording',
          onPressed: _cancelRecording,
        ),
        const Icon(Icons.fiber_manual_record, color: AppColors.danger, size: 16),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'Recording… ${_formatElapsed(_recordingElapsed)}',
            style: const TextStyle(color: AppColors.textPrimary),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.stop_circle, color: AppColors.primary, size: 32),
          tooltip: 'Stop and send',
          onPressed: _stopAndSendRecording,
        ),
      ],
    );
  }

  Widget _buildComposerRow() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        IconButton(
          icon: const Icon(
            Icons.add_circle_outline,
            color: AppColors.primary,
          ),
          onPressed: widget.onAttachPressed,
          tooltip: 'Attach',
        ),
        Expanded(
          child: Container(
            constraints: const BoxConstraints(maxHeight: 120),
            decoration: BoxDecoration(
              color: AppColors.background,
              borderRadius: BorderRadius.circular(22),
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 4,
            ),
            child: TextField(
              controller: _controller,
              onChanged: _onChanged,
              minLines: 1,
              maxLines: 5,
              textInputAction: TextInputAction.newline,
              decoration: const InputDecoration(
                hintText: 'Message',
                border: InputBorder.none,
                isCollapsed: true,
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _controller,
          builder: (context, value, _) {
            final hasText = value.text.trim().isNotEmpty;
            if (hasText) {
              return IconButton(
                icon: const Icon(Icons.send, color: AppColors.primary),
                onPressed: _send,
                tooltip: 'Send',
              );
            }
            return IconButton(
              icon: const Icon(Icons.mic, color: AppColors.primary),
              onPressed: _startRecording,
              tooltip: 'Record voice note',
            );
          },
        ),
      ],
    );
  }
}

class _ReplyBar extends StatelessWidget {
  const _ReplyBar({required this.target, this.onCancel});

  final ChatMessage target;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      color: AppColors.background,
      child: Row(
        children: [
          const Icon(Icons.reply, size: 16, color: AppColors.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Replying to: ${target.isDeleted ? 'deleted message' : target.body}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 16),
            onPressed: onCancel,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
          ),
        ],
      ),
    );
  }
}
