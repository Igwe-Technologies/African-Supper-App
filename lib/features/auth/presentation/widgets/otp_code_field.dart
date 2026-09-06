import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Shared 6-digit OTP input used by [OtpScreen] and the password
/// recovery flow. Digits-only, large centered text for easy entry.
class OtpCodeField extends StatelessWidget {
  const OtpCodeField({
    super.key,
    required this.controller,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      autofocus: autofocus,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      maxLength: 6,
      textAlign: TextAlign.center,
      style: const TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.bold,
        letterSpacing: 8,
      ),
      decoration: const InputDecoration(
        counterText: '',
        hintText: '000000',
        border: OutlineInputBorder(),
      ),
      validator: (value) {
        if (value == null || value.trim().isEmpty) {
          return 'Enter the verification code';
        }
        if (value.trim().length < 4) return 'Code is too short';
        return null;
      },
    );
  }
}
