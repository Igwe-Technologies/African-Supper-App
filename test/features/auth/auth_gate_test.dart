import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'package:flutter_app/core/network/api_client.dart';
import 'package:flutter_app/core/network/token_storage.dart';
import 'package:flutter_app/core/routing/main_shell.dart';
import 'package:flutter_app/core/theme/app_theme.dart';
import 'package:flutter_app/features/auth/data/auth_provider.dart';
import 'package:flutter_app/features/auth/presentation/auth_gate.dart';
import 'package:flutter_app/features/auth/presentation/welcome_screen.dart';
import 'package:flutter_app/features/splash/presentation/splash_screen.dart';

// ignore: implementation_imports, depend_on_referenced_packages
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';

import 'package:flutter_app/features/chats/data/chats_provider.dart';

import '../../helpers/test_harness.dart';

/// Wraps [AuthGate] with every app-wide provider it can transitively
/// reach once authenticated. `MainShell` -> `ChatsTab` requires a
/// `ChatsProvider` in the tree (it calls `context.read<ChatsProvider>()`
/// from `didChangeDependencies`), so these tests must supply one even
/// though they're only exercising auth flows - otherwise mounting
/// `MainShell` throws a `ProviderNotFoundException` during
/// `pumpAndSettle()`. [buildEmptyTestChatsProvider] uses a
/// `ChatSocketService(enabled: false)` so no real WebSocket connection
/// (and no pending reconnect Timer) is ever attempted in these tests.
Widget _appWith(AuthProvider auth) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProvider<ChatsProvider>.value(
        value: buildEmptyTestChatsProvider(),
      ),
    ],
    child: MaterialApp(theme: AppTheme.light, home: const AuthGate()),
  );
}

void main() {
  testWidgets(
    'shows SplashScreen first, then WelcomeScreen when no session is persisted',
    (tester) async {
      FlutterSecureStoragePlatform.instance = TestFlutterSecureStoragePlatform(
        {},
      );
      final apiClient = ApiClient(
        client: MockClient((request) async => http.Response('{}', 500)),
      );
      final auth = AuthProvider(
        apiClient: apiClient,
        tokenStorage: TokenStorage(),
      );

      await tester.pumpWidget(_appWith(auth));
      // Before AuthGate's postFrameCallback runs bootstrap(), it's splash.
      expect(find.byType(SplashScreen), findsOneWidget);

      await tester.pumpAndSettle();

      expect(find.byType(WelcomeScreen), findsOneWidget);
    },
  );

  testWidgets(
    'restores a persisted session and shows MainShell when /auth/me/ succeeds',
    (tester) async {
      final data = <String, String>{};
      FlutterSecureStoragePlatform.instance = TestFlutterSecureStoragePlatform(
        data,
      );

      // Pre-populate secure storage as if a previous app launch logged in.
      final storage = TokenStorage();
      await storage.saveTokens(access: 'fake-access', refresh: 'fake-refresh');

      final apiClient = ApiClient(
        client: MockClient((request) async {
          expect(request.url.path, contains('/auth/me/'));
          return jsonResponse(sampleUserJson());
        }),
      );
      final auth = AuthProvider(apiClient: apiClient, tokenStorage: storage);

      await tester.pumpWidget(_appWith(auth));
      await tester.pumpAndSettle();

      expect(find.byType(MainShell), findsOneWidget);
      expect(auth.status, AuthStatus.authenticated);
    },
  );

  testWidgets(
    'falls back to WelcomeScreen when the persisted token is rejected and refresh fails',
    (tester) async {
      final data = <String, String>{};
      FlutterSecureStoragePlatform.instance = TestFlutterSecureStoragePlatform(
        data,
      );

      final storage = TokenStorage();
      await storage.saveTokens(
        access: 'expired-access',
        refresh: 'expired-refresh',
      );

      final apiClient = ApiClient(
        client: MockClient((request) async {
          if (request.url.path.contains('/auth/me/')) {
            return jsonResponse({
              'detail': 'Token is invalid or expired.',
              'code': 'token_not_valid',
            }, statusCode: 401);
          }
          // token refresh also fails -> session should be cleared entirely.
          return jsonResponse({
            'detail': 'Token is invalid or expired.',
            'code': 'token_invalid',
          }, statusCode: 401);
        }),
      );
      final auth = AuthProvider(apiClient: apiClient, tokenStorage: storage);

      await tester.pumpWidget(_appWith(auth));
      await tester.pumpAndSettle();

      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(auth.status, AuthStatus.unauthenticated);
    },
  );
}
