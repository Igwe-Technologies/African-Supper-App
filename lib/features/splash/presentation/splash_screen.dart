import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../auth/presentation/widgets/auth_scaffold.dart';

/// First screen shown while [AuthProvider.bootstrap] checks secure
/// storage for a persisted session (see [AuthGate]). Purely
/// presentational - all the actual auth-restoration logic lives in
/// AuthProvider/AuthGate so this widget stays trivially testable.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AuthBrandMark(size: 96),
            const SizedBox(height: 24),
            const Text(
              'Sankofa Connect',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Connecting Africa, together',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 32),
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
          ],
        ),
      ),
    );
  }
}
