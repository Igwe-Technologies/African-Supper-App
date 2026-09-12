import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../data/chat_thread_controller.dart';
import '../data/chats_provider.dart';
import '../domain/message.dart';
import '../domain/user_search_result.dart';

/// Result handed back to [ChatThreadScreen] once the user finishes (or
/// cancels) forwarding, so the caller can show a single summary snackbar
/// instead of this screen managing its own post-pop UI.
class ForwardOutcome {
  const ForwardOutcome({required this.successCount, required this.failureCount});

  final int successCount;
  final int failureCount;

  String get summaryMessage {
    if (successCount > 0 && failureCount == 0) {
      return successCount == 1
          ? 'Message forwarded.'
          : 'Message forwarded to $successCount people.';
    }
    if (successCount > 0 && failureCount > 0) {
      return 'Forwarded to $successCount, failed for $failureCount.';
    }
    return 'Could not forward the message.';
  }
}

/// US Track B: "Forward to recipients" UI on top of the already-
/// implemented `ChatRepository.forwardMessage()` / `ChatThreadController.
/// forward()`. Reuses [NewChatScreen]'s people-search pattern (GET
/// /profiles/search/) but allows selecting *multiple* recipients before
/// confirming, since forwarding (unlike starting a single new chat) is
/// naturally a one-to-many action.
class ForwardMessageScreen extends StatefulWidget {
  const ForwardMessageScreen({super.key, required this.message});

  final ChatMessage message;

  @override
  State<ForwardMessageScreen> createState() => _ForwardMessageScreenState();
}

class _ForwardMessageScreenState extends State<ForwardMessageScreen> {
  final _searchController = TextEditingController();
  Timer? _debounce;
  List<UserSearchResult> _results = [];
  final Map<String, UserSearchResult> _selected = {};
  bool _loading = false;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final query = value.trim();
    if (query.length < 2) {
      setState(() {
        _results = [];
        _error = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(query));
  }

  Future<void> _search(String query) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await context
          .read<ChatsProvider>()
          .repository
          .searchUsers(query);
      if (!mounted) return;
      setState(() => _results = results);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _toggleSelected(UserSearchResult user) {
    setState(() {
      if (_selected.containsKey(user.userId)) {
        _selected.remove(user.userId);
      } else {
        _selected[user.userId] = user;
      }
    });
  }

  Future<void> _confirmForward() async {
    if (_selected.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final controller = context.read<ChatThreadController>();
      final result = await controller.forward(
        widget.message.id,
        _selected.keys.toList(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(
        ForwardOutcome(
          successCount: result.forwarded.length,
          failureCount: result.errors.length,
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Forward message'),
        actions: [
          TextButton(
            onPressed: _selected.isEmpty || _sending ? null : _confirmForward,
            child: _sending
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(
                    _selected.isEmpty ? 'Send' : 'Send (${_selected.length})',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            _buildMessagePreview(),
            if (_selected.isNotEmpty) _buildSelectedChips(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: TextField(
                controller: _searchController,
                autofocus: true,
                onChanged: _onChanged,
                decoration: InputDecoration(
                  hintText: 'Search by username or name',
                  prefixIcon: const Icon(Icons.search),
                  filled: true,
                  fillColor: AppColors.background,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildMessagePreview() {
    final message = widget.message;
    String preview;
    if (message.isDeleted) {
      preview = 'Deleted message';
    } else if (message.body.isNotEmpty) {
      preview = message.body;
    } else {
      preview = '${message.messageType.value} attachment';
    }
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(10),
        border: Border(
          left: BorderSide(color: AppColors.primary, width: 3),
        ),
      ),
      child: Text(
        preview,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: AppColors.textSecondary),
      ),
    );
  }

  Widget _buildSelectedChips() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: _selected.values.map((user) {
          return Chip(
            label: Text(user.nameForDisplay),
            onDeleted: () => _toggleSelected(user),
            backgroundColor: AppColors.primary.withValues(alpha: 0.12),
          );
        }).toList(),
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
    if (_searchController.text.trim().length < 2) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Type at least 2 characters to find people to forward this message to. You can select more than one.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ),
      );
    }
    if (_results.isEmpty && !_loading) {
      return const Center(child: Text('No matching users found.'));
    }
    return ListView.separated(
      itemCount: _results.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final user = _results[index];
        final isSelected = _selected.containsKey(user.userId);
        return CheckboxListTile(
          value: isSelected,
          onChanged: (_) => _toggleSelected(user),
          controlAffinity: ListTileControlAffinity.leading,
          secondary: CircleAvatar(
            backgroundColor: AppColors.primary.withValues(alpha: 0.15),
            backgroundImage: user.avatarUrl != null
                ? NetworkImage(user.avatarUrl!)
                : null,
            child: user.avatarUrl == null
                ? Text(
                    user.nameForDisplay.isNotEmpty
                        ? user.nameForDisplay[0].toUpperCase()
                        : '?',
                    style: const TextStyle(
                      color: AppColors.primaryDark,
                      fontWeight: FontWeight.bold,
                    ),
                  )
                : null,
          ),
          title: Text(user.nameForDisplay),
          subtitle: Text('@${user.username}'),
        );
      },
    );
  }
}
