import 'package:flutter/material.dart';
import 'echo_brand.g.dart';

export 'echo_brand.g.dart';
export 'design_system.dart';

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
