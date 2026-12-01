// Widget tests for MessageBubble - purely presentational, so these
// mount it directly with hand-built ChatMessage fixtures (no
// ApiClient/provider plumbing needed) covering: text bubbles (mine vs.
// not mine), the deleted-message state, the "Forwarded" label, and the
// reactions row - the four states a Track B reviewer would most want
// regression coverage on given the new emoji-picker/forward work.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/features/chats/domain/chat_participant.dart';
import 'package:flutter_app/features/chats/domain/message.dart';
import 'package:flutter_app/features/chats/domain/message_type.dart';
import 'package:flutter_app/features/chats/domain/reaction.dart';
import 'package:flutter_app/features/chats/presentation/widgets/message_bubble.dart';

const _sender = ChatParticipant(
  userId: 'user-b',
  username: 'jane',
  displayName: 'Jane Doe',
  isOnline: false,
);

ChatMessage _buildMessage({
  bool isMine = false,
  bool isDeleted = false,
  String body = 'Hello there',
  List<MessageReactionSummary> reactions = const [],
  String? forwardedFrom,
}) {
  return ChatMessage(
    id: 'msg-1',
    conversationId: 'conv-1',
    sender: _sender,
    messageType: ChatMessageType.text,
    body: body,
    reactions: reactions,
    isMine: isMine,
    isDeleted: isDeleted,
    forwardedFrom: forwardedFrom,
    createdAt: DateTime(2025, 1, 1, 12, 0),
  );
}

Widget _wrap(Widget child) {
  return MaterialApp(
    home: Scaffold(body: child),
  );
}

void main() {
  testWidgets('renders text body for a normal message', (tester) async {
    await tester.pumpWidget(
      _wrap(
        MessageBubble(message: _buildMessage(), onLongPress: () {}),
      ),
    );

    expect(find.text('Hello there'), findsOneWidget);
  });

  testWidgets(
    'shows "This message was deleted" placeholder and hides the body',
    (tester) async {
      await tester.pumpWidget(
        _wrap(
          MessageBubble(
            message: _buildMessage(isDeleted: true, body: ''),
            onLongPress: () {},
          ),
        ),
      );

      expect(find.text('This message was deleted'), findsOneWidget);
      expect(find.byIcon(Icons.block), findsOneWidget);
    },
  );

  testWidgets('long-press is disabled on a deleted message', (tester) async {
    var longPressed = false;
    await tester.pumpWidget(
      _wrap(
        MessageBubble(
          message: _buildMessage(isDeleted: true, body: ''),
          onLongPress: () => longPressed = true,
        ),
      ),
    );

    await tester.longPress(find.text('This message was deleted'));
    await tester.pump();
    expect(longPressed, isFalse);
  });

  testWidgets('long-press triggers onLongPress on a normal message', (
    tester,
  ) async {
    var longPressed = false;
    await tester.pumpWidget(
      _wrap(
        MessageBubble(
          message: _buildMessage(),
          onLongPress: () => longPressed = true,
        ),
      ),
    );

    await tester.longPress(find.text('Hello there'));
    await tester.pump();
    expect(longPressed, isTrue);
  });

  testWidgets('shows a "Forwarded" label when forwardedFrom is set', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        MessageBubble(
          message: _buildMessage(forwardedFrom: 'original-msg-id'),
          onLongPress: () {},
        ),
      ),
    );

    expect(find.text('Forwarded'), findsOneWidget);
    expect(find.byIcon(Icons.forward), findsOneWidget);
  });

  testWidgets('does not show "Forwarded" label for a normal message', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(MessageBubble(message: _buildMessage(), onLongPress: () {})),
    );

    expect(find.text('Forwarded'), findsNothing);
  });

  testWidgets('renders the reactions row with emoji + count', (tester) async {
    await tester.pumpWidget(
      _wrap(
        MessageBubble(
          message: _buildMessage(
            reactions: const [
              MessageReactionSummary(
                emoji: '👍',
                count: 3,
                reactedByMe: true,
              ),
            ],
          ),
          onLongPress: () {},
        ),
      ),
    );

    expect(find.text('👍 3'), findsOneWidget);
  });

  testWidgets('aligns my own messages to the right', (tester) async {
    await tester.pumpWidget(
      _wrap(
        MessageBubble(message: _buildMessage(isMine: true), onLongPress: () {}),
      ),
    );

    final align = tester.widget<Align>(find.byType(Align));
    expect(align.alignment, Alignment.centerRight);
  });

  testWidgets('aligns other people\'s messages to the left', (tester) async {
    await tester.pumpWidget(
      _wrap(
        MessageBubble(
          message: _buildMessage(isMine: false),
          onLongPress: () {},
        ),
      ),
    );

    final align = tester.widget<Align>(find.byType(Align));
    expect(align.alignment, Alignment.centerLeft);
  });
}
