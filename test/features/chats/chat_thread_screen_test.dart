// Widget tests for ChatThreadScreen - exercises the real
// ApiClient -> ChatRepository -> ChatThreadController stack via a
// mocked HTTP client (socket disabled, matching test_harness.dart's
// philosophy). Covers: loading + rendering message history, sending a
// text message, the search AppBar action, and the Track B additions
// (message-actions sheet exposing React/Forward, the full emoji
// picker, and navigating into ForwardMessageScreen).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:flutter_app/core/theme/app_theme.dart';
import 'package:flutter_app/features/chats/data/chats_provider.dart';
import 'package:flutter_app/features/chats/presentation/chat_thread_screen.dart';
import 'package:flutter_app/features/chats/presentation/forward_message_screen.dart';
import 'package:flutter_app/features/chats/presentation/message_search_screen.dart';

import '../../helpers/test_harness.dart';

const _conversationId = 'conv-1';

Widget _wrap(ChatsProvider chats) {
  return ChangeNotifierProvider<ChatsProvider>.value(
    value: chats,
    child: MaterialApp(
      theme: AppTheme.light,
      home: const ChatThreadScreen(conversationId: _conversationId),
    ),
  );
}

/// Builds a [ChatsProvider] whose conversation list already contains
/// [_conversationId] (required by ChatThreadScreen._buildTitle, which
/// throws if the conversation can't be found and the list is empty) and
/// wires the messaging endpoints ChatThreadController needs on init:
/// GET .../messages/ (history) and POST .../read/ (mark-read).
Future<ChatsProvider> _buildReadyChatsProvider({
  List<Map<String, dynamic>> initialMessages = const [],
  Future<void> Function(http_Request request)? onRequest,
}) async {
  final chats = buildTestChatsProvider(
    handler: (request) async {
      if (request.method == 'GET' &&
          request.url.path.endsWith('/messaging/conversations/')) {
        return jsonListResponse([
          sampleConversationJson(id: _conversationId),
        ]);
      }
      if (request.method == 'GET' &&
          request.url.path.contains(
            '/messaging/conversations/$_conversationId/messages/',
          )) {
        return jsonResponse({'results': initialMessages, 'next': null});
      }
      if (request.method == 'POST' &&
          request.url.path.contains(
            '/messaging/conversations/$_conversationId/read/',
          )) {
        return jsonResponse({'marked_read': []});
      }
      if (request.method == 'POST' &&
          request.url.path.contains('/messages/') &&
          !request.url.path.contains('/reactions/') &&
          !request.url.path.contains('/forward/')) {
        // Sending a new text message.
        return jsonResponse(
          sampleMessageJson(id: 'msg-new', body: 'Hello world', isMine: true),
        );
      }
      return jsonResponse({}, statusCode: 500);
    },
  );
  await chats.refresh();
  return chats;
}

// http.Request isn't imported directly to keep this helper file-local
// and dependency-light; typedef alias avoids an unused import warning
// if the optional hook above isn't used by every test.
typedef http_Request = Object;

void main() {
  testWidgets('loads and displays message history', (tester) async {
    final chats = await _buildReadyChatsProvider(
      initialMessages: [
        sampleMessageJson(id: 'msg-1', body: 'Hi there', isMine: false),
      ],
    );

    await tester.pumpWidget(_wrap(chats));
    await tester.pumpAndSettle();

    expect(find.text('Hi there'), findsOneWidget);
  });

  testWidgets('shows the empty-history placeholder when there are no messages', (
    tester,
  ) async {
    final chats = await _buildReadyChatsProvider();

    await tester.pumpWidget(_wrap(chats));
    await tester.pumpAndSettle();

    expect(find.textContaining('No messages yet'), findsOneWidget);
  });

  testWidgets('sending a text message appends it to the list', (
    tester,
  ) async {
    final chats = await _buildReadyChatsProvider();

    await tester.pumpWidget(_wrap(chats));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Hello world');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();

    expect(find.text('Hello world'), findsOneWidget);
  });

  testWidgets('tapping the search icon opens a scoped MessageSearchScreen', (
    tester,
  ) async {
    final chats = await _buildReadyChatsProvider();

    await tester.pumpWidget(_wrap(chats));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Search in conversation'));
    await tester.pumpAndSettle();

    expect(find.byType(MessageSearchScreen), findsOneWidget);
    final searchScreen = tester.widget<MessageSearchScreen>(
      find.byType(MessageSearchScreen),
    );
    expect(searchScreen.conversationId, _conversationId);
  });

  testWidgets(
    'long-pressing a message opens the actions sheet with Reply/React/Forward',
    (tester) async {
      final chats = await _buildReadyChatsProvider(
        initialMessages: [
          sampleMessageJson(id: 'msg-1', body: 'Hi there', isMine: false),
        ],
      );

      await tester.pumpWidget(_wrap(chats));
      await tester.pumpAndSettle();

      await tester.longPress(find.text('Hi there'));
      await tester.pumpAndSettle();

      expect(find.text('Reply'), findsOneWidget);
      expect(find.text('React'), findsOneWidget);
      expect(find.text('Forward'), findsOneWidget);
    },
  );

  testWidgets(
    'tapping React opens the full emoji picker (not just a single hardcoded emoji)',
    (tester) async {
      final chats = await _buildReadyChatsProvider(
        initialMessages: [
          sampleMessageJson(id: 'msg-1', body: 'Hi there', isMine: false),
        ],
      );

      await tester.pumpWidget(_wrap(chats));
      await tester.pumpAndSettle();

      await tester.longPress(find.text('Hi there'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('React'));
      await tester.pumpAndSettle();

      // The full emoji keyboard (many selectable emoji, category tabs)
      // is shown, replacing the old single "React 👍" action.
      expect(find.text('React with'), findsOneWidget);
      expect(find.text('React 👍'), findsNothing);
    },
  );

  testWidgets('tapping Forward navigates to ForwardMessageScreen', (
    tester,
  ) async {
    final chats = await _buildReadyChatsProvider(
      initialMessages: [
        sampleMessageJson(id: 'msg-1', body: 'Hi there', isMine: false),
      ],
    );

    await tester.pumpWidget(_wrap(chats));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Hi there'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forward'));
    await tester.pumpAndSettle();

    expect(find.byType(ForwardMessageScreen), findsOneWidget);
  });

  testWidgets('a deleted message\'s actions sheet has no Forward action', (
    tester,
  ) async {
    final chats = await _buildReadyChatsProvider(
      initialMessages: [
        sampleMessageJson(
          id: 'msg-1',
          body: '',
          isMine: true,
          isDeleted: true,
        ),
      ],
    );

    await tester.pumpWidget(_wrap(chats));
    await tester.pumpAndSettle();

    // MessageBubble disables long-press entirely for deleted messages
    // (see onLongPress: message.isDeleted ? null : onLongPress), so the
    // actions sheet - and therefore Forward - is unreachable for them.
    await tester.longPress(find.text('This message was deleted'));
    await tester.pumpAndSettle();

    expect(find.text('Forward'), findsNothing);
  });
}
