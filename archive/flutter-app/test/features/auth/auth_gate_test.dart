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
import 'package:flutter_app/features/auth/presentation/login_screen.dart';
import 'package:flutter_app/features/auth/presentation/otp_screen.dart';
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

  // Regression tests for "login doesn't take you into the app": these
  // mount the *real* pushed-route navigation stack (AuthGate -> pushed
  // WelcomeScreen -> pushed LoginScreen/OtpScreen), matching exactly
  // how main.dart wires things up in production - unlike
  // login_screen_test.dart/otp_screen_test.dart, which mount those
  // screens directly as MaterialApp.home and so can't catch a bug
  // where a successful login updates AuthProvider.status correctly
  // but leaves the pushed screen covering the now-updated AuthGate.
  testWidgets(
    'password login navigates all the way to MainShell, not stuck on the login form',
    (tester) async {
      FlutterSecureStoragePlatform.instance = TestFlutterSecureStoragePlatform(
        {},
      );
      final apiClient = ApiClient(
        client: MockClient((request) async {
          if (request.url.path.contains('/auth/login/')) {
            return jsonResponse(sampleAuthSessionJson());
          }
          if (request.url.path.contains('/auth/me/')) {
            // MainShell mounts every tab via IndexedStack immediately
            // (not lazily), and ProfileTab.initState() eagerly calls
            // refreshCurrentUser() - hit once MainShell is reached.
            return jsonResponse(sampleUserJson());
          }
          return jsonResponse({}, statusCode: 500);
        }),
      );
      final auth = AuthProvider(apiClient: apiClient, tokenStorage: TokenStorage());

      await tester.pumpWidget(_appWith(auth));
      await tester.pumpAndSettle();
      expect(find.byType(WelcomeScreen), findsOneWidget);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Log in'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);

      await tester.enterText(find.byType(TextFormField).at(0), '+23276000000');
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'Correct-Horse-42!',
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Log in'));
      await tester.pumpAndSettle();

      expect(auth.status, AuthStatus.authenticated);
      // The real bug: without popping back to the root route, LoginScreen
      // (or WelcomeScreen underneath it) would still be on screen here
      // even though auth.status already flipped to authenticated.
      expect(find.byType(MainShell), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);
      expect(find.byType(WelcomeScreen), findsNothing);
    },
  );

  testWidgets(
    'OTP login navigates all the way to MainShell, not stuck on the OTP screen',
    (tester) async {
      FlutterSecureStoragePlatform.instance = TestFlutterSecureStoragePlatform(
        {},
      );
      final apiClient = ApiClient(
        client: MockClient((request) async {
          if (request.url.path.contains('/auth/otp/request/')) {
            return jsonResponse({'detail': 'Code sent.'});
          }
          if (request.url.path.contains('/auth/otp/verify/')) {
            return jsonResponse(sampleAuthSessionJson());
          }
          if (request.url.path.contains('/auth/me/')) {
            // MainShell mounts every tab via IndexedStack immediately
            // (not lazily), and ProfileTab.initState() eagerly calls
            // refreshCurrentUser() - hit once MainShell is reached.
            return jsonResponse(sampleUserJson());
          }
          return jsonResponse({}, statusCode: 500);
        }),
      );
      final auth = AuthProvider(apiClient: apiClient, tokenStorage: TokenStorage());

      await tester.pumpWidget(_appWith(auth));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(OutlinedButton, 'Log in'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Log in with a code instead'));
      await tester.pump();
      await tester.enterText(
        find.descendant(
          of: find.byType(LoginScreen),
          matching: find.byType(TextFormField),
        ),
        '+23276000000',
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Send code'));
      // OtpScreen's 60s cooldown Timer keeps re-scheduling frames, so
      // pumpAndSettle would never observe "settled" here - use bounded
      // pumps instead (matches the existing OtpScreen/registration
      // tests' documented workaround for the same Timer).
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(OtpScreen), findsOneWidget);

      // LoginScreen's own routes stay mounted (offstage) underneath the
      // pushed OtpScreen, so a bare `.first` finder would just as
      // easily find LoginScreen's phone field again - scope explicitly
      // to widgets inside OtpScreen.
      await tester.enterText(
        find.descendant(
          of: find.byType(OtpScreen),
          matching: find.byType(TextFormField),
        ),
        '123456',
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Verify'));
      await tester.pump();
      await tester.pump();
      // popUntil triggers a route-removal transition; give it enough
      // bounded pumps to finish animating out (can't use pumpAndSettle -
      // OtpScreen's still-alive 60s cooldown Timer would spin forever).
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      expect(auth.status, AuthStatus.authenticated);
      expect(find.byType(MainShell), findsOneWidget);
      expect(find.byType(OtpScreen), findsNothing);
    },
  );
}
