import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../data/chats_provider.dart';
import '../domain/message.dart';
import '../domain/message_type.dart';
import 'chat_thread_screen.dart';
import 'widgets/chat_time_format.dart';

/// US Track B: message search UI on top of the already-implemented
/// `ChatRepository.search()` (GET /messaging/search/?q=...).
///
/// Two modes, both backed by the same endpoint:
/// - Global search (no [conversationId]) - reached from the Chats tab,
///   searches across every conversation the user is part of.
/// - Scoped search ([conversationId] set) - reached from inside an open
///   [ChatThreadScreen] via its search AppBar action, restricts results
///   to that single conversation via `?conversation_id=`.
///
/// Matches the backend's `MessageSearchView.MAX_RESULTS = 30` and its
/// "query must be at least 2 characters" validation (returns 400 below
/// that length - avoided client-side rather than round-tripped).
class MessageSearchScreen extends StatefulWidget {
  const MessageSearchScreen({super.key, this.conversationId});

  final String? conversationId;

  @override
  State<MessageSearchScreen> createState() => _MessageSearchScreenState();
}

class _MessageSearchScreenState extends State<MessageSearchScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  List<ChatMessage> _results = [];
  bool _loading = false;
  bool _searchedOnce = false;
  String? _error;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final query = value.trim();
    if (query.length < 2) {
      setState(() {
        _results = [];
        _error = null;
        _searchedOnce = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 400), () => _search(query));
  }

  Future<void> _search(String query) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await context.read<ChatsProvider>().repository.search(
        query: query,
        conversationId: widget.conversationId,
      );
      if (!mounted) return;
      setState(() {
        _results = results;
        _searchedOnce = true;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openResult(ChatMessage message) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatThreadScreen(conversationId: message.conversationId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isScoped = widget.conversationId != null;
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _controller,
          autofocus: true,
          onChanged: _onChanged,
          decoration: InputDecoration(
            hintText: isScoped
                ? 'Search in this conversation'
                : 'Search all messages',
            border: InputBorder.none,
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_loading)
              const LinearProgressIndicator(minHeight: 2)
            else
              const SizedBox(height: 2),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _error!,
            style: const TextStyle(color: AppColors.danger),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    if (_controller.text.trim().length < 2) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            widget.conversationId != null
                ? 'Type at least 2 characters to search messages in this conversation.'
                : 'Type at least 2 characters to search across all your conversations.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textSecondary),
          ),
        ),
      );
    }
    if (_results.isEmpty && !_loading && _searchedOnce) {
      return const Center(child: Text('No messages found.'));
    }
    return ListView.separated(
      itemCount: _results.length,
      separatorBuilder: (_, __) => const Divider(height: 1, indent: 16),
      itemBuilder: (context, index) {
        final message = _results[index];
        return ListTile(
          leading: CircleAvatar(
            backgroundColor: AppColors.primary.withValues(alpha: 0.15),
            backgroundImage: message.sender.avatarUrl != null
                ? NetworkImage(message.sender.avatarUrl!)
                : null,
            child: message.sender.avatarUrl == null
                ? Text(
                    message.sender.nameForDisplay.isNotEmpty
                        ? message.sender.nameForDisplay[0].toUpperCase()
                        : '?',
                    style: const TextStyle(
                      color: AppColors.primaryDark,
                      fontWeight: FontWeight.bold,
                    ),
                  )
                : null,
          ),
          title: Text(message.sender.nameForDisplay),
          subtitle: Text(
            message.messageType == ChatMessageType.text
                ? message.body
                : '${message.messageType.value} · ${message.body}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Text(
            formatConversationTimestamp(message.createdAt),
            style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
          ),
          onTap: () => _openResult(message),
        );
      },
    );
  }
}
