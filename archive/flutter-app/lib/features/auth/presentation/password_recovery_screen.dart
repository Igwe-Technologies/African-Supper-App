import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../data/auth_provider.dart';
import 'widgets/auth_scaffold.dart';
import 'widgets/otp_code_field.dart';

/// US-2.3 forgot-password support flow: request a reset OTP by phone,
/// then confirm the code + a new password in a single step (mirrors the
/// backend's `/auth/password/reset/request/` + `/confirm/` pair).
///
/// A 3-step wizard within one screen (rather than pushing a second OTP
/// screen) because the backend's confirm endpoint combines OTP
/// verification and password reset in a single call.
class PasswordRecoveryScreen extends StatefulWidget {
  const PasswordRecoveryScreen({super.key});

  @override
  State<PasswordRecoveryScreen> createState() => _PasswordRecoveryScreenState();
}

enum _Step { requestCode, resetPassword, done }

class _PasswordRecoveryScreenState extends State<PasswordRecoveryScreen> {
  final _requestFormKey = GlobalKey<FormState>();
  final _resetFormKey = GlobalKey<FormState>();

  final _phoneController = TextEditingController();
  final _codeController = TextEditingController();
  final _newPasswordController = TextEditingController();

  _Step _step = _Step.requestCode;
  bool _obscurePassword = true;
  String? _errorMessage;

  @override
  void dispose() {
    _phoneController.dispose();
    _codeController.dispose();
    _newPasswordController.dispose();
    super.dispose();
  }

  Future<void> _requestCode() async {
    setState(() => _errorMessage = null);
    if (!_requestFormKey.currentState!.validate()) return;

    final auth = context.read<AuthProvider>();
    try {
      await auth.passwordResetRequest(
        phoneNumber: _phoneController.text.trim(),
      );
      setState(() => _step = _Step.resetPassword);
    } on ApiException catch (e) {
      setState(() => _errorMessage = e.message);
    }
  }

  Future<void> _confirmReset() async {
    setState(() => _errorMessage = null);
    if (!_resetFormKey.currentState!.validate()) return;

    final auth = context.read<AuthProvider>();
    try {
      await auth.passwordResetConfirm(
        phoneNumber: _phoneController.text.trim(),
        code: _codeController.text.trim(),
        newPassword: _newPasswordController.text,
      );
      setState(() => _step = _Step.done);
    } on ApiException catch (e) {
      setState(() => _errorMessage = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    return AuthScaffold(
      title: 'Reset password',
      child: switch (_step) {
        _Step.requestCode => _buildRequestStep(auth),
        _Step.resetPassword => _buildResetStep(auth),
        _Step.done => _buildDoneStep(),
      },
    );
  }

  Widget _buildRequestStep(AuthProvider auth) {
    return Form(
      key: _requestFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          const Text(
            'Forgot your password?',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          const Text(
            "Enter your phone number and we'll send you a reset code.",
            style: TextStyle(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 24),
          TextFormField(
            controller: _phoneController,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText: 'Phone number',
              hintText: '+23276000000',
              prefixIcon: Icon(Icons.phone_outlined),
              border: OutlineInputBorder(),
            ),
            validator: (value) {
              final v = value?.trim() ?? '';
              if (v.isEmpty) return 'Phone number is required';
              if (!RegExp(r'^\+[1-9]\d{7,14}$').hasMatch(v)) {
                return 'Enter a valid international number, e.g. +23276000000';
              }
              return null;
            },
          ),
          if (_errorMessage != null) AuthErrorBanner(message: _errorMessage!),
          const SizedBox(height: 24),
          ElevatedButton(
            onPressed: auth.busy ? null : _requestCode,
            style: ElevatedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            child: auth.busy
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: Colors.white,
                    ),
                  )
                : const Text('Send reset code'),
          ),
        ],
      ),
    );
  }

  Widget _buildResetStep(AuthProvider auth) {
    return Form(
      key: _resetFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          const Text(
            'Enter code and new password',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          Text(
            'Code sent to ${_phoneController.text.trim()}',
            style: const TextStyle(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 24),
          OtpCodeField(controller: _codeController, autofocus: true),
          const SizedBox(height: 16),
          TextFormField(
            controller: _newPasswordController,
            obscureText: _obscurePassword,
            decoration: InputDecoration(
              labelText: 'New password',
              helperText: 'At least 10 characters.',
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscurePassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
              ),
              border: const OutlineInputBorder(),
            ),
            validator: (value) {
              final v = value ?? '';
              if (v.isEmpty) return 'New password is required';
              if (v.length < 10) {
                return 'Password must be at least 10 characters';
              }
              return null;
            },
          ),
          if (_errorMessage != null) AuthErrorBanner(message: _errorMessage!),
          const SizedBox(height: 24),
          ElevatedButton(
            onPressed: auth.busy ? null : _confirmReset,
            style: ElevatedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            child: auth.busy
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: Colors.white,
                    ),
                  )
                : const Text('Reset password'),
          ),
          const SizedBox(height: 12),
          Center(
            child: TextButton(
              onPressed: auth.busy
                  ? null
                  : () => setState(() => _step = _Step.requestCode),
              child: const Text('Use a different phone number'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDoneStep() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 32),
        const Icon(
          Icons.check_circle_outline,
          color: AppColors.secondary,
          size: 64,
        ),
        const SizedBox(height: 16),
        const Text(
          'Password reset successful',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        const Text(
          'All previous sessions have been logged out for your security. '
          'Please log in again with your new password.',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.textSecondary),
        ),
        const SizedBox(height: 24),
        ElevatedButton(
          onPressed: () => Navigator.of(context).pop(),
          style: ElevatedButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
          ),
          child: const Text('Back to log in'),
        ),
      ],
    );
  }
}
