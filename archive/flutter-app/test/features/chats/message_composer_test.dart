// Widget tests for MessageComposer - purely presentational/callback-
// driven (no ApiClient/provider needed): text send, attach button,
// typing-change notification, and the reply bar (shown/cancelled) - the
// composer behaviours ChatThreadScreen depends on to wire up sending
// and the reply flow correctly.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/features/chats/domain/chat_participant.dart';
import 'package:flutter_app/features/chats/domain/message.dart';
import 'package:flutter_app/features/chats/domain/message_type.dart';
import 'package:flutter_app/features/chats/presentation/widgets/message_composer.dart';

const _sender = ChatParticipant(
  userId: 'user-b',
  username: 'jane',
  displayName: 'Jane Doe',
  isOnline: false,
);

ChatMessage _buildMessage({String body = 'Original message'}) {
  return ChatMessage(
    id: 'msg-1',
    conversationId: 'conv-1',
    sender: _sender,
    messageType: ChatMessageType.text,
    body: body,
    reactions: const [],
    isMine: false,
    isDeleted: false,
    createdAt: DateTime(2025, 1, 1, 12, 0),
  );
}

Widget _wrap(Widget child) {
  return MaterialApp(home: Scaffold(body: child));
}

void main() {
  testWidgets('typing text and tapping send calls onSendText with the text', (
    tester,
  ) async {
    String? sentText;
    await tester.pumpWidget(
      _wrap(
        MessageComposer(
          onSendText: (text) => sentText = text,
          onAttachPressed: () {},
          onTypingChanged: (_) {},
          onSendVoiceNote: (_) {},
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'Hello world');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();

    expect(sentText, 'Hello world');
  });

  testWidgets('composer input clears after sending', (tester) async {
    await tester.pumpWidget(
      _wrap(
        MessageComposer(
          onSendText: (_) {},
          onAttachPressed: () {},
          onTypingChanged: (_) {},
          onSendVoiceNote: (_) {},
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'Hello world');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, isEmpty);
  });

  testWidgets('tapping the attach button calls onAttachPressed', (
    tester,
  ) async {
    var attachPressed = false;
    await tester.pumpWidget(
      _wrap(
        MessageComposer(
          onSendText: (_) {},
          onAttachPressed: () => attachPressed = true,
          onTypingChanged: (_) {},
          onSendVoiceNote: (_) {},
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.add_circle_outline));
    await tester.pump();

    expect(attachPressed, isTrue);
  });

  testWidgets(
    'shows the mic icon when the field is empty, send icon once text is entered',
    (tester) async {
      await tester.pumpWidget(
        _wrap(
          MessageComposer(
            onSendText: (_) {},
            onAttachPressed: () {},
            onTypingChanged: (_) {},
            onSendVoiceNote: (_) {},
          ),
        ),
      );

      expect(find.byIcon(Icons.mic), findsOneWidget);
      expect(find.byIcon(Icons.send), findsNothing);

      await tester.enterText(find.byType(TextField), 'Hi');
      await tester.pump();

      expect(find.byIcon(Icons.send), findsOneWidget);
      expect(find.byIcon(Icons.mic), findsNothing);
    },
  );

  testWidgets('notifies onTypingChanged(true) then (false) when text is cleared', (
    tester,
  ) async {
    final typingEvents = <bool>[];
    await tester.pumpWidget(
      _wrap(
        MessageComposer(
          onSendText: (_) {},
          onAttachPressed: () {},
          onTypingChanged: typingEvents.add,
          onSendVoiceNote: (_) {},
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'Hi');
    await tester.pump();
    expect(typingEvents, [true]);

    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(typingEvents, [true, false]);
  });

  testWidgets('shows the reply bar with the target message body', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        MessageComposer(
          onSendText: (_) {},
          onAttachPressed: () {},
          onTypingChanged: (_) {},
          onSendVoiceNote: (_) {},
          replyTarget: _buildMessage(body: 'Original message'),
          onCancelReply: () {},
        ),
      ),
    );

    expect(find.textContaining('Original message'), findsOneWidget);
  });

  testWidgets('cancelling the reply bar calls onCancelReply', (tester) async {
    var cancelled = false;
    await tester.pumpWidget(
      _wrap(
        MessageComposer(
          onSendText: (_) {},
          onAttachPressed: () {},
          onTypingChanged: (_) {},
          onSendVoiceNote: (_) {},
          replyTarget: _buildMessage(),
          onCancelReply: () => cancelled = true,
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();

    expect(cancelled, isTrue);
  });

  testWidgets('does not show a reply bar when replyTarget is null', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        MessageComposer(
          onSendText: (_) {},
          onAttachPressed: () {},
          onTypingChanged: (_) {},
          onSendVoiceNote: (_) {},
        ),
      ),
    );

    expect(find.textContaining('Replying to'), findsNothing);
  });

  testWidgets('sending blank/whitespace-only text does not call onSendText', (
    tester,
  ) async {
    var called = false;
    await tester.pumpWidget(
      _wrap(
        MessageComposer(
          onSendText: (_) => called = true,
          onAttachPressed: () {},
          onTypingChanged: (_) {},
          onSendVoiceNote: (_) {},
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    // Whitespace-only text still shows the mic icon (per _onChanged's
    // isTyping = value.trim().isNotEmpty check), so there's no send
    // button to tap - confirms the composer doesn't offer to send it.
    expect(find.byIcon(Icons.send), findsNothing);
    expect(called, isFalse);
  });
}
