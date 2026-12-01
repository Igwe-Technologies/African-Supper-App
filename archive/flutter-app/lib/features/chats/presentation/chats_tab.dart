import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_theme.dart';
import '../data/chats_provider.dart';
import 'chat_thread_screen.dart';
import 'message_search_screen.dart';
import 'new_chat_screen.dart';
import 'widgets/conversation_list_tile.dart';

/// Sprint 4: real conversation list, replacing the earlier placeholder.
/// Loads the user's conversations, keeps them live via the shared
/// WebSocket connection (new messages/presence - see [ChatsProvider]),
/// and lets the user start a new chat via [NewChatScreen].
class ChatsTab extends StatefulWidget {
  const ChatsTab({super.key});

  @override
  State<ChatsTab> createState() => _ChatsTabState();
}

class _ChatsTabState extends State<ChatsTab> {
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.read<ChatsProvider>().start();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final chats = context.watch<ChatsProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Chats'),
        actions: [
          IconButton(
            icon: const Icon(Icons.manage_search),
            tooltip: 'Search messages',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const MessageSearchScreen()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.person_search),
            tooltip: 'New chat',
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const NewChatScreen())),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const NewChatScreen())),
        backgroundColor: AppColors.primary,
        child: const Icon(Icons.chat_bubble_outline, color: Colors.white),
      ),
      body: SafeArea(child: _buildBody(chats)),
    );
  }

  Widget _buildBody(ChatsProvider chats) {
    if (chats.loading && chats.conversations.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (chats.lastError != null && chats.conversations.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.wifi_off,
                size: 48,
                color: AppColors.textSecondary,
              ),
              const SizedBox(height: 12),
              Text(
                chats.lastError!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.textSecondary),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () => chats.refresh(),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }
    if (chats.conversations.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 40,
                backgroundColor: AppColors.primary.withValues(alpha: 0.12),
                child: const Icon(
                  Icons.chat_bubble_outline,
                  size: 40,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'No conversations yet',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              const Text(
                'Tap the search icon to find someone and start chatting.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: chats.refresh,
      child: ListView.separated(
        itemCount: chats.conversations.length,
        separatorBuilder: (_, __) => const Divider(height: 1, indent: 72),
        itemBuilder: (context, index) {
          final conversation = chats.conversations[index];
          return ConversationListTile(
            conversation: conversation,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) =>
                    ChatThreadScreen(conversationId: conversation.id),
              ),
            ),
          );
        },
      ),
    );
  }
}
