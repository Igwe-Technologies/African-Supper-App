import 'package:flutter/material.dart';
import 'echo_brand.g.dart';

export 'echo_brand.g.dart';

/// Color roles from the shared Echo palette.
class AppColors {
  AppColors._();
  static const primary = Color(EchoPalette.primary);
  static const primaryDark = Color(EchoPalette.primaryDark);
  static const secondary = Color(EchoPalette.secondary);
  static const gold = Color(EchoPalette.gold);
  static const background = Color(EchoPalette.background);
  static const surface = Color(EchoPalette.surface);
  static const textPrimary = Color(EchoPalette.textPrimary);
  static const textSecondary = Color(EchoPalette.textSecondary);
  static const danger = Color(EchoPalette.danger);
}

class EchoLogo extends StatelessWidget {
  const EchoLogo({super.key, this.size = 48, this.wordmark = false});
  final double size;
  final bool wordmark;
  @override
  Widget build(BuildContext context) {
    final image = Image.asset(
      wordmark ? EchoBrand.logo : EchoBrand.mark,
      width: size,
      height: size,
      fit: BoxFit.contain,
      semanticLabel: EchoBrand.name,
    );
    return wordmark
        ? ClipRRect(borderRadius: BorderRadius.circular(20), child: image)
        : ClipOval(child: image);
  }
}

class AppTheme {
  AppTheme._();
  static ThemeData get light {
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.primary,
      primary: AppColors.primary,
      onPrimary: AppColors.textPrimary,
      secondary: AppColors.secondary,
      onSecondary: Colors.white,
      tertiary: AppColors.gold,
      onTertiary: AppColors.textPrimary,
      surface: AppColors.surface,
      onSurface: AppColors.textPrimary,
      error: AppColors.danger,
      onError: Colors.white,
    );
    final base = ThemeData(useMaterial3: true, colorScheme: scheme);
    final text = base.textTheme.apply(
      bodyColor: AppColors.textPrimary,
      displayColor: AppColors.textPrimary,
    );
    final typography = text.copyWith(
      headlineLarge: text.headlineLarge?.copyWith(
          fontWeight: FontWeight.w700, height: 1.12, letterSpacing: -.8),
      headlineMedium: text.headlineMedium?.copyWith(
          fontWeight: FontWeight.w700, height: 1.16, letterSpacing: -.55),
      headlineSmall: text.headlineSmall
          ?.copyWith(fontWeight: FontWeight.w700, height: 1.22),
      titleLarge: text.titleLarge?.copyWith(
          fontWeight: FontWeight.w700, height: 1.24, letterSpacing: -.35),
      titleMedium: text.titleMedium?.copyWith(
          fontWeight: FontWeight.w600, height: 1.30, letterSpacing: 0),
      bodyLarge: text.bodyLarge?.copyWith(height: 1.5, letterSpacing: .05),
      bodyMedium: text.bodyMedium?.copyWith(height: 1.48, letterSpacing: .08),
      bodySmall: text.bodySmall
          ?.copyWith(height: 1.42, color: AppColors.textSecondary),
      labelLarge: text.labelLarge
          ?.copyWith(fontWeight: FontWeight.w600, letterSpacing: .1),
      labelMedium: text.labelMedium
          ?.copyWith(fontWeight: FontWeight.w600, letterSpacing: .14),
    );
    return base.copyWith(
      scaffoldBackgroundColor: AppColors.background,
      textTheme: typography,
      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleTextStyle: typography.titleLarge,
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.textPrimary,
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: AppColors.primaryDark),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(foregroundColor: AppColors.primaryDark),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 48),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.surface,
        modalBackgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppColors.surface,
        indicatorColor: AppColors.secondary.withOpacity(.13),
        labelTextStyle: WidgetStateProperty.resolveWith(
            (states) => typography.labelMedium?.copyWith(
                  color: states.contains(WidgetState.selected)
                      ? AppColors.textPrimary
                      : AppColors.textSecondary,
                )),
        iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
              color: states.contains(WidgetState.selected)
                  ? AppColors.primaryDark
                  : AppColors.textSecondary,
            )),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: AppColors.surface,
        indicatorColor: AppColors.gold.withOpacity(.28),
        selectedIconTheme: const IconThemeData(color: AppColors.primaryDark),
        unselectedIconTheme:
            const IconThemeData(color: AppColors.textSecondary),
      ),
      cardTheme: CardTheme(
        elevation: 0,
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: scheme.outlineVariant.withOpacity(.6)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surface,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppColors.primaryDark, width: 2),
        ),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }
}
