import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/routing/main_shell.dart';
import '../../splash/presentation/splash_screen.dart';
import '../data/auth_provider.dart';
import 'welcome_screen.dart';

/// Root navigation switch driven entirely by [AuthProvider.status]:
///
///  - [AuthStatus.unknown]         -> [SplashScreen] (checking secure
///                                    storage for a persisted session)
///  - [AuthStatus.unauthenticated] -> [WelcomeScreen] (register/login)
///  - [AuthStatus.authenticated]   -> [MainShell] (the real app)
///
/// This is the single place in the app that decides "is the user logged
/// in" - no other screen should make that decision independently.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  @override
  void initState() {
    super.initState();
    // Runs once per app launch: restore a persisted session (if any)
    // from secure storage before deciding which screen to show.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<AuthProvider>().bootstrap();
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = context.watch<AuthProvider>().status;

    switch (status) {
      case AuthStatus.unknown:
        return const SplashScreen();
      case AuthStatus.unauthenticated:
        return const WelcomeScreen();
      case AuthStatus.authenticated:
        return const MainShell();
    }
  }
}
