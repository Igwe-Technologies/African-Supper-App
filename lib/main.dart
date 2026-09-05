import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/config/app_config.dart';
import 'core/network/api_client.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/data/auth_provider.dart';
import 'features/auth/presentation/auth_gate.dart';
import 'features/chats/data/chats_provider.dart';

void main() {
  runApp(const SankofaConnectApp());
}

/// Root widget for Sankofa Connect - the African super-app.
///
/// App shell, theming, and DI wiring. `AuthProvider` is created once
/// here (above the whole widget tree) so every feature module -
/// including future sprints - can read auth state via `context.watch`
/// without re-plumbing it. Feature modules other than auth are
/// placeholders until their dedicated sprints are implemented.
class SankofaConnectApp extends StatelessWidget {
  const SankofaConnectApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<ApiClient>(create: (_) => ApiClient()),
        ChangeNotifierProvider<AuthProvider>(
          create: (context) =>
              AuthProvider(apiClient: context.read<ApiClient>()),
        ),
        ChangeNotifierProvider<ChatsProvider>(
          create: (context) =>
              ChatsProvider(apiClient: context.read<ApiClient>()),
        ),
      ],
      child: MaterialApp(
        title: AppConfig.appName,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        home: const AuthGate(),
      ),
    );
  }
}
