import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/config/app_config.dart';
import 'core/network/api_client.dart';
import 'core/routing/main_shell.dart';
import 'core/theme/app_theme.dart';

void main() {
  runApp(const SankofaConnectApp());
}

/// Root widget for Sankofa Connect - the African super-app.
///
/// Sprint 0 scope: app shell, theming, and DI wiring only. Feature
/// modules (messaging, wallet, marketplace, etc.) are placeholders
/// until their dedicated sprints are implemented.
class SankofaConnectApp extends StatelessWidget {
  const SankofaConnectApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [Provider<ApiClient>(create: (_) => ApiClient())],
      child: MaterialApp(
        title: AppConfig.appName,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        home: const MainShell(),
      ),
    );
  }
}
