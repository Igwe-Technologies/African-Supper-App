// Widget tests for NewChatScreen - exercises the real
// ApiClient -> ChatRepository -> ChatsProvider stack via a mocked HTTP
// client (same philosophy as test_harness.dart's auth tests): typing a
// query debounces into a GET /profiles/search/ call, results render,
// and tapping a result opens (or reuses) a conversation and navigates
// into ChatThreadScreen.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:flutter_app/core/theme/app_theme.dart';
import 'package:flutter_app/features/chats/data/chats_provider.dart';
import 'package:flutter_app/features/chats/presentation/chat_thread_screen.dart';
import 'package:flutter_app/features/chats/presentation/new_chat_screen.dart';

import '../../helpers/test_harness.dart';

Widget _wrap(ChatsProvider chats) {
  return ChangeNotifierProvider<ChatsProvider>.value(
    value: chats,
    child: MaterialApp(theme: AppTheme.light, home: const NewChatScreen()),
  );
}

void main() {
  testWidgets(
    'shows a hint until at least 2 characters are typed, no request fired',
    (tester) async {
      var searchCalled = false;
      final chats = buildTestChatsProvider(
        handler: (request) async {
          if (request.url.path.contains('/profiles/search/')) {
            searchCalled = true;
          }
          return jsonResponse({'results': []});
        },
      );

      await tester.pumpWidget(_wrap(chats));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Type at least 2 characters'),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextField), 'a');
      await tester.pump(const Duration(milliseconds: 500));

      expect(searchCalled, isFalse);
    },
  );

  testWidgets('typing 2+ characters searches and renders results', (
    tester,
  ) async {
    final chats = buildTestChatsProvider(
      handler: (request) async {
        if (request.url.path.contains('/profiles/search/')) {
          return jsonResponse({
            'results': [sampleUserSearchResultJson()],
          });
        }
        return jsonResponse({}, statusCode: 500);
      },
    );

    await tester.pumpWidget(_wrap(chats));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'am');
    // NewChatScreen debounces the search by 350ms.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('Amina Kamara'), findsOneWidget);
    expect(find.text('@amina'), findsOneWidget);
  });

  testWidgets('shows "No matching users found" when the search is empty', (
    tester,
  ) async {
    final chats = buildTestChatsProvider(
      handler: (request) async => jsonResponse({'results': []}),
    );

    await tester.pumpWidget(_wrap(chats));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'zz');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('No matching users found.'), findsOneWidget);
  });

  testWidgets('surfaces a backend error message', (tester) async {
    final chats = buildTestChatsProvider(
      handler: (request) async {
        if (request.url.path.contains('/profiles/search/')) {
          return jsonResponse(
            {'detail': 'Search is temporarily unavailable.'},
            statusCode: 503,
          );
        }
        return jsonResponse({}, statusCode: 500);
      },
    );

    await tester.pumpWidget(_wrap(chats));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'am');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.textContaining('temporarily unavailable'), findsOneWidget);
  });

  testWidgets(
    'tapping a result opens a conversation and navigates to ChatThreadScreen',
    (tester) async {
      final chats = buildTestChatsProvider(
        handler: (request) async {
          if (request.url.path.contains('/profiles/search/')) {
            return jsonResponse({
              'results': [sampleUserSearchResultJson()],
            });
          }
          if (request.method == 'POST' &&
              request.url.path.contains('/messaging/conversations/')) {
            return jsonResponse(sampleConversationJson());
          }
          return jsonResponse({}, statusCode: 500);
        },
      );

      await tester.pumpWidget(_wrap(chats));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'am');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Amina Kamara'));
      await tester.pumpAndSettle();

      expect(find.byType(ChatThreadScreen), findsOneWidget);
      expect(find.byType(NewChatScreen), findsNothing);
    },
  );
}
