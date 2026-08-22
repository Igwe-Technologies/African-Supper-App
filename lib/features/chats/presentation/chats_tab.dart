import 'package:flutter/material.dart';

import '../../../core/widgets/placeholder_scaffold.dart';

class ChatsTab extends StatelessWidget {
  const ChatsTab({super.key});

  @override
  Widget build(BuildContext context) {
    return const PlaceholderScaffold(
      title: 'Chats',
      icon: Icons.chat_bubble_outline,
      description:
          '1:1 and group messaging, voice/video calls will be implemented '
          'in the Messaging & Calls sprints.',
    );
  }
}
