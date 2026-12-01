import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/network/api_client.dart';
import '../data/auth_provider.dart';
import 'otp_screen.dart';
import 'password_recovery_screen.dart';
import 'widgets/auth_scaffold.dart';

enum _LoginChannel { phone, email }

enum _LoginMethod { password, otp }

/// US-2.3: login with phone or email, via password or OTP. All four
/// combinations map to one of the four backend login endpoints through
/// [AuthProvider].
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _identifierController = TextEditingController();
  final _passwordController = TextEditingController();

  _LoginChannel _channel = _LoginChannel.phone;
  _LoginMethod _method = _LoginMethod.password;
  bool _obscurePassword = true;
  String? _errorMessage;
  bool _showReactivate = false;

  @override
  void dispose() {
    _identifierController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _errorMessage = null;
      _showReactivate = false;
    });
    if (!_formKey.currentState!.validate()) return;

    final auth = context.read<AuthProvider>();
    final identifier = _identifierController.text.trim();

    try {
      if (_method == _LoginMethod.password) {
        if (_channel == _LoginChannel.phone) {
          await auth.passwordLogin(
            phoneNumber: identifier,
            password: _passwordController.text,
          );
        } else {
          await auth.emailPasswordLogin(
            email: identifier,
            password: _passwordController.text,
          );
        }
        // AuthProvider.status is now `authenticated` and AuthGate (at
        // the root of the navigator) has already rebuilt to MainShell
        // underneath this screen - but it's still hidden behind this
        // pushed route until we pop back to it. Without this, a
        // correct login just sits on the login form looking like
        // nothing happened.
        if (!mounted) return;
        Navigator.of(context).popUntil((route) => route.isFirst);
      } else {
        if (_channel == _LoginChannel.phone) {
          await auth.otpLoginRequest(phoneNumber: identifier);
          if (!mounted) return;
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => OtpScreen(
                purpose: OtpPurpose.phoneLogin,
                phoneNumber: identifier,
              ),
            ),
          );
        } else {
          await auth.emailOtpLoginRequest(email: identifier);
          if (!mounted) return;
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) =>
                  OtpScreen(purpose: OtpPurpose.emailLogin, email: identifier),
            ),
          );
        }
      }
    } on ApiException catch (e) {
      if (e.code == 'account_deactivated') {
        setState(() {
          _errorMessage = e.message;
          _showReactivate = _channel == _LoginChannel.phone;
        });
      } else {
        setState(() => _errorMessage = e.message);
      }
    }
  }

  Future<void> _startReactivation() async {
    final auth = context.read<AuthProvider>();
    final phoneNumber = _identifierController.text.trim();
    try {
      await auth.repository.reactivateRequest(phoneNumber: phoneNumber);
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => OtpScreen(
            purpose: OtpPurpose.reactivation,
            phoneNumber: phoneNumber,
          ),
        ),
      );
    } on ApiException catch (e) {
      setState(() => _errorMessage = e.message);
    }
  }

  String? _identifierValidator(String? value) {
    final v = value?.trim() ?? '';
    if (v.isEmpty) {
      return _channel == _LoginChannel.phone
          ? 'Phone number is required'
          : 'Email is required';
    }
    if (_channel == _LoginChannel.phone) {
      if (!RegExp(r'^\+[1-9]\d{7,14}$').hasMatch(v)) {
        return 'Enter a valid international number, e.g. +23276000000';
      }
    } else {
      if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v)) {
        return 'Enter a valid email address';
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    return AuthScaffold(
      title: 'Log in',
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
            SegmentedButton<_LoginChannel>(
              segments: const [
                ButtonSegment(
                  value: _LoginChannel.phone,
                  label: Text('Phone'),
                  icon: Icon(Icons.phone_outlined),
                ),
                ButtonSegment(
                  value: _LoginChannel.email,
                  label: Text('Email'),
                  icon: Icon(Icons.email_outlined),
                ),
              ],
              selected: {_channel},
              onSelectionChanged: (selection) => setState(() {
                _channel = selection.first;
                _identifierController.clear();
                _errorMessage = null;
              }),
            ),
            const SizedBox(height: 20),
            TextFormField(
              controller: _identifierController,
              keyboardType: _channel == _LoginChannel.phone
                  ? TextInputType.phone
                  : TextInputType.emailAddress,
              decoration: InputDecoration(
                labelText: _channel == _LoginChannel.phone
                    ? 'Phone number'
                    : 'Email',
                hintText: _channel == _LoginChannel.phone
                    ? '+23276000000'
                    : 'you@example.com',
                prefixIcon: Icon(
                  _channel == _LoginChannel.phone
                      ? Icons.phone_outlined
                      : Icons.email_outlined,
                ),
                border: const OutlineInputBorder(),
              ),
              validator: _identifierValidator,
            ),
            const SizedBox(height: 16),
            if (_method == _LoginMethod.password)
              TextFormField(
                controller: _passwordController,
                obscureText: _obscurePassword,
                decoration: InputDecoration(
                  labelText: 'Password',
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
                validator: (value) => (value == null || value.isEmpty)
                    ? 'Password is required'
                    : null,
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => setState(() {
                  _method = _method == _LoginMethod.password
                      ? _LoginMethod.otp
                      : _LoginMethod.password;
                  _errorMessage = null;
                }),
                child: Text(
                  _method == _LoginMethod.password
                      ? 'Log in with a code instead'
                      : 'Log in with password instead',
                ),
              ),
            ),
            if (_method == _LoginMethod.password)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const PasswordRecoveryScreen(),
                    ),
                  ),
                  child: const Text('Forgot password?'),
                ),
              ),
            if (_errorMessage != null) AuthErrorBanner(message: _errorMessage!),
            if (_showReactivate)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TextButton(
                  onPressed: auth.busy ? null : _startReactivation,
                  child: const Text('Reactivate my account'),
                ),
              ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: auth.busy ? null : _submit,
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
                  : Text(
                      _method == _LoginMethod.password ? 'Log in' : 'Send code',
                    ),
            ),
            const SizedBox(height: 16),
            Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text("Don't have an account? Create one"),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
