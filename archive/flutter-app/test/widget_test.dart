// Sprint 0 smoke test (updated for Sprint 2's auth gate): verifies the
// 5-tab navigation shell (Home | Chats | Market | Wallet | Profile)
// renders correctly once a user is authenticated.
//
// The full app (`SankofaConnectApp`) now boots into `AuthGate`, which
// shows a splash screen while restoring a persisted session and then
// routes to either the welcome flow or `MainShell`. That routing logic
// is covered by test/features/auth/auth_gate_test.dart; this file keeps
// testing `MainShell` directly (its own widget, unchanged since Sprint
// 0). `MainShell`'s `ProfileTab` reads `AuthProvider` in `initState`
// (via `IndexedStack`, every tab builds immediately), so this test
// still needs a real `AuthProvider` in the tree, backed by an in-memory
// secure-storage platform and a mocked HTTP client.

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'package:flutter_app/core/network/api_client.dart';
import 'package:flutter_app/core/network/token_storage.dart';
import 'package:flutter_app/core/routing/main_shell.dart';
import 'package:flutter_app/core/theme/app_theme.dart';
import 'package:flutter_app/features/auth/data/auth_provider.dart';
import 'package:flutter_app/features/chats/data/chats_provider.dart';

// ignore: implementation_imports, depend_on_referenced_packages
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';

import 'helpers/test_harness.dart';

void main() {
  testWidgets('MainShell shows the 5-tab bottom navigation shell', (
    WidgetTester tester,
  ) async {
    FlutterSecureStoragePlatform.instance = TestFlutterSecureStoragePlatform(
      {},
    );
    // ProfileTab (rendered eagerly inside MainShell's IndexedStack) calls
    // AuthProvider.refreshCurrentUser() -> GET /auth/me/ in initState, so
    // the mock must answer it successfully or ProfileTab's loading
    // spinner would animate forever and pumpAndSettle would never settle.
    final apiClient = ApiClient(
      client: MockClient((request) async => jsonResponse(sampleUserJson())),
    );
    final auth = AuthProvider(
      apiClient: apiClient,
      tokenStorage: TokenStorage(),
    );
    // ChatsTab (also rendered eagerly inside the IndexedStack) reads
    // ChatsProvider in didChangeDependencies - see auth_gate_test.dart's
    // _appWith for the same requirement.
    final chats = buildEmptyTestChatsProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<ChatsProvider>.value(value: chats),
        ],
        child: MaterialApp(theme: AppTheme.light, home: const MainShell()),
      ),
    );
    await tester.pumpAndSettle();

    // All 5 bottom nav destinations are present.
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Chats'), findsOneWidget);
    expect(find.text('Market'), findsOneWidget);
    expect(find.text('Wallet'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);

    // Tapping Wallet tab navigates to the Wallet placeholder screen.
    await tester.tap(find.text('Wallet'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Digital wallet, P2P transfers and virtual gifts will be '
        'implemented in the Wallet & Ledger sprint, backed by an '
        'auditable transaction ledger.',
      ),
      findsOneWidget,
    );
  });
}
