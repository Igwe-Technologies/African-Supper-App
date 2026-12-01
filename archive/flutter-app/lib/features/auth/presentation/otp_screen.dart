import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../data/auth_provider.dart';
import 'widgets/auth_scaffold.dart';
import 'widgets/otp_code_field.dart';

/// Which flow this OTP screen instance is completing - determines which
/// [AuthProvider] method verifies the code and which resend call to use.
/// All four purposes here end in an issued session (the backend's
/// register-verify / otp-verify / email-otp-verify / reactivate-confirm
/// endpoints all return an [AuthSession]).
enum OtpPurpose { registration, phoneLogin, emailLogin, reactivation }

/// US-2.2/US-2.3: single OTP-entry screen reused across every flow that
/// verifies a 6-digit code and results in a session being issued. Also
/// implements the 60s resend cooldown UX matching the backend's
/// `OTP_RESEND_COOLDOWN_SECONDS`.
class OtpScreen extends StatefulWidget {
  const OtpScreen({
    super.key,
    required this.purpose,
    this.phoneNumber,
    this.email,
    this.password,
  }) : assert(
         phoneNumber != null || email != null,
         'OtpScreen requires a phoneNumber or email destination',
       );

  final OtpPurpose purpose;
  final String? phoneNumber;
  final String? email;

  /// Only used for [OtpPurpose.registration] to complete account setup
  /// in the same call as OTP verification.
  final String? password;

  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  final _formKey = GlobalKey<FormState>();
  final _codeController = TextEditingController();

  String? _errorMessage;
  int _cooldownSeconds = 60;
  Timer? _timer;

  String get _destination => widget.phoneNumber ?? widget.email ?? '';

  @override
  void initState() {
    super.initState();
    _startCooldown();
  }

  @override
  void dispose() {
    _codeController.dispose();
    _timer?.cancel();
    super.dispose();
  }

  void _startCooldown() {
    setState(() => _cooldownSeconds = 60);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_cooldownSeconds <= 1) {
        timer.cancel();
        setState(() => _cooldownSeconds = 0);
      } else {
        setState(() => _cooldownSeconds -= 1);
      }
    });
  }

  Future<void> _resend() async {
    setState(() => _errorMessage = null);
    final auth = context.read<AuthProvider>();
    try {
      switch (widget.purpose) {
        case OtpPurpose.registration:
          await auth.registerRequest(
            phoneNumber: widget.phoneNumber!,
            email: widget.email,
            password: widget.password,
          );
          break;
        case OtpPurpose.phoneLogin:
          await auth.otpLoginRequest(phoneNumber: widget.phoneNumber!);
          break;
        case OtpPurpose.emailLogin:
          await auth.emailOtpLoginRequest(email: widget.email!);
          break;
        case OtpPurpose.reactivation:
          await auth.repository.reactivateRequest(
            phoneNumber: widget.phoneNumber!,
          );
          break;
      }
      _startCooldown();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('A new code has been sent.')),
        );
      }
    } on ApiException catch (e) {
      setState(() => _errorMessage = e.message);
    }
  }

  Future<void> _verify() async {
    setState(() => _errorMessage = null);
    if (!_formKey.currentState!.validate()) return;

    final auth = context.read<AuthProvider>();
    final code = _codeController.text.trim();

    try {
      switch (widget.purpose) {
        case OtpPurpose.registration:
          await auth.registerVerify(
            phoneNumber: widget.phoneNumber!,
            code: code,
            email: widget.email,
            password: widget.password,
          );
          break;
        case OtpPurpose.phoneLogin:
          await auth.otpLoginVerify(
            phoneNumber: widget.phoneNumber!,
            code: code,
          );
          break;
        case OtpPurpose.emailLogin:
          await auth.emailOtpLoginVerify(email: widget.email!, code: code);
          break;
        case OtpPurpose.reactivation:
          final deviceIdValue = await auth.deviceId;
          final session = await auth.repository.reactivateConfirm(
            phoneNumber: widget.phoneNumber!,
            code: code,
            deviceId: deviceIdValue,
          );
          // Reuse AuthProvider's session bootstrap indirectly: simplest
          // correct approach is to route through passwordLogin-style
          // persistence via a follow-up me() refresh after manually
          // setting tokens - but AuthProvider doesn't expose a public
          // "adopt session" hook, so for reactivation we log in again
          // via bootstrap-equivalent below.
          await auth.adoptSession(session);
          break;
      }
      // AuthProvider.status is now `authenticated` and AuthGate (at
      // the root of the navigator) has already rebuilt to MainShell
      // underneath this pushed screen - pop back to reveal it. Without
      // this, a correct code just sits on the OTP screen looking like
      // nothing happened.
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
    } on ApiException catch (e) {
      setState(() => _errorMessage = e.message);
    }
  }

  String get _title {
    switch (widget.purpose) {
      case OtpPurpose.registration:
        return 'Verify your number';
      case OtpPurpose.phoneLogin:
        return 'Enter login code';
      case OtpPurpose.emailLogin:
        return 'Enter login code';
      case OtpPurpose.reactivation:
        return 'Reactivate account';
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    return AuthScaffold(
      title: _title,
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
            Text(
              'Enter the 6-digit code sent to',
              style: const TextStyle(color: AppColors.textSecondary),
            ),
            Text(
              _destination,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 24),
            OtpCodeField(controller: _codeController, autofocus: true),
            if (_errorMessage != null) AuthErrorBanner(message: _errorMessage!),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: auth.busy ? null : _verify,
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
                  : const Text('Verify'),
            ),
            const SizedBox(height: 16),
            Center(
              child: _cooldownSeconds > 0
                  ? Text(
                      'Resend code in ${_cooldownSeconds}s',
                      style: const TextStyle(color: AppColors.textSecondary),
                    )
                  : TextButton(
                      onPressed: auth.busy ? null : _resend,
                      child: const Text('Resend code'),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
