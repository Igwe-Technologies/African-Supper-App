// Widget tests for ChatsTab - exercises the real
// ApiClient -> ChatRepository -> ChatsProvider stack via a mocked HTTP
// client: empty state, populated conversation list, error+retry state,
// and the two AppBar actions (search messages / new chat) navigating to
// the right screens.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:flutter_app/core/theme/app_theme.dart';
import 'package:flutter_app/features/chats/data/chats_provider.dart';
import 'package:flutter_app/features/chats/presentation/chat_thread_screen.dart';
import 'package:flutter_app/features/chats/presentation/chats_tab.dart';
import 'package:flutter_app/features/chats/presentation/message_search_screen.dart';
import 'package:flutter_app/features/chats/presentation/new_chat_screen.dart';

import '../../helpers/test_harness.dart';

Widget _wrap(ChatsProvider chats) {
  return ChangeNotifierProvider<ChatsProvider>.value(
    value: chats,
    child: MaterialApp(theme: AppTheme.light, home: const ChatsTab()),
  );
}

void main() {
  testWidgets(
    'shows the empty state when there are no conversations',
    (tester) async {
      final chats = buildTestChatsProvider(
        handler: (request) async => jsonListResponse(const []),
      );

      await tester.pumpWidget(_wrap(chats));
      await tester.pumpAndSettle();

      expect(find.text('No conversations yet'), findsOneWidget);
    },
  );

  testWidgets('renders a conversation returned by the backend', (
    tester,
  ) async {
    final chats = buildTestChatsProvider(
      handler: (request) async => jsonListResponse([
        sampleConversationJson(
          otherParticipant: sampleParticipantJson(displayName: 'Jane Doe'),
          lastMessage: sampleMessageJson(body: 'See you soon!'),
          unreadCount: 2,
        ),
      ]),
    );

    await tester.pumpWidget(_wrap(chats));
    await tester.pumpAndSettle();

    expect(find.text('Jane Doe'), findsOneWidget);
    expect(find.text('See you soon!'), findsOneWidget);
    expect(find.text('2'), findsOneWidget); // unread badge
  });

  testWidgets('shows an error state with a retry button on failure', (
    tester,
  ) async {
    final chats = buildTestChatsProvider(
      handler: (request) async =>
          jsonResponse({'detail': 'Network error.'}, statusCode: 500),
    );

    await tester.pumpWidget(_wrap(chats));
    await tester.pumpAndSettle();

    expect(find.text('Network error.'), findsOneWidget);
    expect(find.widgetWithText(ElevatedButton, 'Retry'), findsOneWidget);
  });

  testWidgets('tapping a conversation navigates to ChatThreadScreen', (
    tester,
  ) async {
    final chats = buildTestChatsProvider(
      handler: (request) async {
        if (request.method == 'GET' &&
            request.url.path.endsWith('/messaging/conversations/')) {
          return jsonListResponse([
            sampleConversationJson(
              otherParticipant: sampleParticipantJson(displayName: 'Jane Doe'),
            ),
          ]);
        }
        return jsonResponse({}, statusCode: 500);
      },
    );

    await tester.pumpWidget(_wrap(chats));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Jane Doe'));
    await tester.pumpAndSettle();

    expect(find.byType(ChatThreadScreen), findsOneWidget);
  });

  testWidgets(
    'tapping the "Search messages" action opens MessageSearchScreen',
    (tester) async {
      final chats = buildEmptyTestChatsProvider();

      await tester.pumpWidget(_wrap(chats));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Search messages'));
      await tester.pumpAndSettle();

      expect(find.byType(MessageSearchScreen), findsOneWidget);
    },
  );

  testWidgets('tapping the "New chat" action opens NewChatScreen', (
    tester,
  ) async {
    final chats = buildEmptyTestChatsProvider();

    await tester.pumpWidget(_wrap(chats));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('New chat'));
    await tester.pumpAndSettle();

    expect(find.byType(NewChatScreen), findsOneWidget);
  });

  testWidgets(
    'tapping the floating action button also opens NewChatScreen',
    (tester) async {
      final chats = buildEmptyTestChatsProvider();

      await tester.pumpWidget(_wrap(chats));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();

      expect(find.byType(NewChatScreen), findsOneWidget);
    },
  );
}
