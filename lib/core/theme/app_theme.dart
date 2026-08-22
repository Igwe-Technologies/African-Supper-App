import 'package:flutter/material.dart';

/// App-wide visual identity for Sankofa Connect.
///
/// Palette: warm terracotta/gold accent (African textile inspired) on a
/// clean neutral base, aiming for a modern, trustworthy, mobile-first
/// look suitable for both social/chat surfaces and financial (wallet)
/// surfaces. Kept centralized here so every feature module stays visually
/// consistent as new modules (transport, jobs, events) are added later.
class AppColors {
  AppColors._();

  static const Color primary = Color(0xFFE0652D); // terracotta
  static const Color primaryDark = Color(0xFFB84F1F);
  static const Color secondary = Color(0xFF1E7A5F); // deep green accent
  static const Color gold = Color(0xFFE8B33D);
  static const Color background = Color(0xFFFAF7F2);
  static const Color surface = Colors.white;
  static const Color textPrimary = Color(0xFF221A16);
  static const Color textSecondary = Color(0xFF6E6259);
  static const Color danger = Color(0xFFCC3333);
}

class AppTheme {
  AppTheme._();

  static ThemeData get light {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppColors.primary,
        primary: AppColors.primary,
        secondary: AppColors.secondary,
        surface: AppColors.surface,
        brightness: Brightness.light,
      ),
      scaffoldBackgroundColor: AppColors.background,
    );

    return base.copyWith(
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: AppColors.surface,
        elevation: 1,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        margin: EdgeInsets.zero,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      tabBarTheme: const TabBarThemeData(
        labelColor: AppColors.primary,
        unselectedLabelColor: AppColors.textSecondary,
        indicatorColor: AppColors.primary,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: AppColors.surface,
        selectedItemColor: AppColors.primary,
        unselectedItemColor: AppColors.textSecondary,
        showUnselectedLabels: true,
        type: BottomNavigationBarType.fixed,
      ),
      textTheme: base.textTheme.apply(
        bodyColor: AppColors.textPrimary,
        displayColor: AppColors.textPrimary,
      ),
    );
  }
}
