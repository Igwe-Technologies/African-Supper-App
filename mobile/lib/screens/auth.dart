import 'package:flutter/material.dart';
import '../api.dart';
import '../ui.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<LoginPage> createState() => _LoginState();
}

class _LoginState extends State<LoginPage> {
  final phone = TextEditingController(),
      password = TextEditingController(),
      code = TextEditingController();
  bool busy = false, sent = false, email = true;
  String mode = 'password';
  String? error;
  @override
  void dispose() {
    phone.dispose();
    password.dispose();
    code.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final identity = {email ? 'email' : 'phone_number': phone.text.trim()};
      if (mode == 'register') {
        await widget.api.authenticate(email ? 'auth/email/register/' : 'auth/phone/register/', {
          ...identity, 'password': password.text,
        }, newAccount: true);
        password.clear();
      } else if (mode != 'password' && !sent) {
        await widget.api.request(
            mode == 'register'
                ? 'auth/register/'
                : email
                    ? 'auth/email/otp/request/'
                    : 'auth/otp/request/',
            method: 'POST',
            data: identity,
            auth: false);
        if (mounted) setState(() => sent = true);
      } else {
        await widget.api.authenticate(
            mode == 'register'
                ? 'auth/register/verify/'
                : mode == 'otp'
                    ? (email ? 'auth/email/otp/verify/' : 'auth/otp/verify/')
                    : (email ? 'auth/email/login/' : 'auth/login/'),
            {
              ...identity,
              if (mode != 'otp') 'password': password.text,
              if (sent) 'code': code.text.trim()
            });
        password.clear();
        code.clear();
      }
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> emailReset() async {
    String address = '';
    final ok = await edit(context, title: 'Recover your account',
      action: 'Send reset code',
      description: 'Use an email you previously verified on this account. Email delivery must be enabled by Sankofa Connect.',
      fields: const [Field('email', 'Verified email address', type: TextInputType.emailAddress)],
      save: (d) async {
        address = d['email'];
        await widget.api.request('auth/email/password/reset/request/', method: 'POST', data: d, auth: false);
      });
    if (!ok || !mounted) return;
    await edit(context, title: 'Reset password',
      fields: const [Field('code', 'Six-digit email code', max: 6),
        Field('new_password', 'New password', secret: true, max: 128)],
      save: (d) async {
        await widget.api.request('auth/email/password/reset/confirm/',
          method: 'POST', data: {...d, 'email': address}, auth: false);
      });
  }

  Future<void> reset() async {
    String number = '';
    final ok = await edit(context,
        title: 'Reset password',
        action: 'Send code',
        fields: const [
          Field('phone_number', 'Registered phone number',
              type: TextInputType.phone)
        ], save: (d) async {
      number = d['phone_number'];
      await widget.api.request('auth/password/reset/request/',
          method: 'POST', data: d, auth: false);
    });
    if (!ok || !mounted) return;
    await edit(context, title: 'Choose a new password', fields: const [
      Field('code', 'SMS code', max: 10),
      Field('new_password', 'New password', secret: true, max: 128)
    ], save: (d) async {
      await widget.api.request('auth/password/reset/confirm/',
          method: 'POST', data: {...d, 'phone_number': number}, auth: false);
    });
  }

  Future<void> reactivate() async {
    String number = '';
    final sent = await edit(context,
        title: 'Reactivate account',
        action: 'Send code',
        fields: const [
          Field('phone_number', 'Registered phone number',
              type: TextInputType.phone)
        ], save: (d) async {
      number = d['phone_number'];
      await widget.api.request('auth/account/reactivate/request/',
          method: 'POST', data: d, auth: false);
    });
    if (!sent || !mounted) return;
    Json? verification;
    final ok = await edit(context,
        title: 'Verify your phone',
        action: 'Reactivate',
        fields: const [Field('code', 'SMS verification code', max: 10)],
        save: (d) async {
      // Authentication notifies the root after this form has closed.
      verification = {...d, 'phone_number': number};
    });
    if (ok && mounted && verification != null) {
      await attempt(
          context,
          () => widget.api
              .authenticate('auth/account/reactivate/confirm/', verification!));
    }
  }

  void change(String v) => setState(() {
        mode = v;
        sent = false;
        email = true;
        error = null;
        code.clear();
        password.clear();
      });
  @override
  Widget build(BuildContext c) => Scaffold(
      body: SafeArea(
          child: Center(
              child: SingleChildScrollView(
                  padding: const EdgeInsets.all(28),
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Center(child: SankofaLogo(size: 210)),
                            const SizedBox(height: 24),
                            Text('Sankofa Connect',
                                textAlign: TextAlign.center,
                                style: Theme.of(c)
                                    .textTheme
                                    .headlineMedium
                                    ?.copyWith(
                                        color: AppColors.textPrimary,
                                        fontWeight: FontWeight.w800)),
                            const Padding(
                                padding: EdgeInsets.symmetric(vertical: 20),
                                child: Text(
                                    'Your people. Your community.\nA place to belong.',
                                    textAlign: TextAlign.center)),
                            Text(
                                mode == 'register'
                                    ? 'Create your account'
                                    : 'Welcome back',
                                style: Theme.of(c).textTheme.titleLarge),
                            const SizedBox(height: 20),
                            TextField(
                                controller: phone,
                                enabled: !busy && !sent,
                                keyboardType: email
                                    ? TextInputType.emailAddress
                                    : TextInputType.phone,
                                decoration: InputDecoration(
                                    labelText: email
                                        ? 'Email address'
                                        : 'Phone number',
                                    hintText:
                                        email ? 'you@example.com' : '+232…')),
                            const SizedBox(height: 16),
                            if (mode == 'password' ||
                                mode == 'register')
                              TextField(
                                  controller: password,
                                  enabled: !busy,
                                  obscureText: true,
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  decoration: const InputDecoration(
                                      labelText: 'Password')),
                            if (sent)
                              Padding(
                                  padding: const EdgeInsets.only(top: 16),
                                  child: TextField(
                                      controller: code,
                                      enabled: !busy,
                                      keyboardType: TextInputType.number,
                                      autofillHints: const [
                                        AutofillHints.oneTimeCode
                                      ],
                                      decoration: const InputDecoration(
                                          labelText: 'Verification code'))),
                            if (mode == 'register')
                              const Note(
                                  'Use at least 10 characters, with uppercase, lowercase, a number and a symbol.'),
                            if (error != null) Note(error!),
                            const SizedBox(height: 20),
                            FilledButton(
                                onPressed: busy ? null : submit,
                                child: Text(busy
                                    ? 'Please wait…'
                                    : mode == 'password'
                                        ? 'Sign in'
                                        : mode == 'register'
                                            ? 'Create account'
                                        : !sent
                                            ? 'Send verification code'
                                            : mode == 'register'
                                                ? 'Create account'
                                                : 'Verify and sign in')),
                            if (sent)
                              TextButton(
                                  onPressed: busy
                                      ? null
                                      : () => setState(() {
                                            sent = false;
                                            code.clear();
                                          }),
                                  child: const Text(
                                      'Change number or request another code')),
                            if (!sent && mode != 'otp')
                              TextButton(
                                  onPressed: busy
                                      ? null
                                      : () => setState(() {
                                            email = !email;
                                            phone.clear();
                                          }),
                                  child: Text(email
                                      ? 'Use phone number'
                                      : 'Use email address')),
                            if (mode == 'password') TextButton(
                              onPressed: busy ? null : emailReset,
                              child: const Text('Recover using verified email')),
                            if (const bool.fromEnvironment('ENABLE_PHONE_AUTH') && mode == 'password')
                              TextButton(
                                  onPressed: busy ? null : reset,
                                  child: const Text('Forgot password?')),
                            if (const bool.fromEnvironment('ENABLE_PHONE_AUTH')) TextButton(
                                onPressed: busy ? null : reactivate,
                                child: const Text('Reactivate an account')),
                            Wrap(alignment: WrapAlignment.center, children: [
                              TextButton(
                                  onPressed: busy
                                      ? null
                                      : () => change(mode == 'register'
                                          ? 'password'
                                          : 'register'),
                                  child: Text(mode == 'register'
                                      ? 'Sign in instead'
                                      : 'Create an account')),
                              if (const bool.fromEnvironment('ENABLE_PHONE_AUTH')) TextButton(
                                  onPressed: busy
                                      ? null
                                      : () => change(
                                          mode == 'otp' ? 'password' : 'otp'),
                                  child: Text(mode == 'otp'
                                      ? 'Use password'
                                      : 'Sign in with a code'))
                            ]),
                            const SizedBox(height: 20),
                            const Text(
                                'Sessions stay in memory. We never upload your address book automatically.',
                                style: TextStyle(
                                    fontSize: 12, color: Colors.black54),
                                textAlign: TextAlign.center)
                          ]))))));
}

class ProfileSetupPage extends StatefulWidget {
  const ProfileSetupPage({super.key, required this.api});
  final SankofaApi api;

  @override
  State<ProfileSetupPage> createState() => _ProfileSetupPageState();
}

class _ProfileSetupPageState extends State<ProfileSetupPage> {
  final name = TextEditingController();
  final username = TextEditingController();
  bool loading = true;
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final profile = obj(await widget.api.request('profiles/me/'));
      if (!mounted) return;
      if (username.text.isEmpty) username.text = '${profile['username'] ?? ''}';
      if (name.text.isEmpty) name.text = '${profile['display_name'] ?? ''}';
    } catch (_) {
      if (mounted) setState(() => error = 'Couldn’t load your current names. You can enter a new name or skip.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> finish({required bool save}) async {
    setState(() { busy = true; error = null; });
    try {
      final handle = username.text.trim();
      if (save && (handle.isNotEmpty || name.text.trim().isNotEmpty)) {
        await widget.api.request('profiles/me/', method: 'PATCH', data: {
          if (name.text.trim().isNotEmpty) 'display_name': name.text.trim(),
          if (handle.isNotEmpty) 'username': handle,
        });
      }
      await widget.api.finishProfileSetup();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    name.dispose();
    username.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Frame(
    title: 'Set up your profile',
    child: ListView(padding: const EdgeInsets.all(24), children: [
      const Note('Choose how your name appears and the @username people can search for. You can change both later.'),
      if (loading) const LinearProgressIndicator(),
      TextField(controller: name, enabled: !busy && !loading, maxLength: 80,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(labelText: 'Display name')),
      TextField(controller: username, enabled: !busy && !loading, maxLength: 20,
        autocorrect: false, enableSuggestions: false,
        decoration: const InputDecoration(labelText: 'Username', prefixText: '@',
          helperText: '3–20 letters, numbers or underscores')),
      if (error != null) Note(error!),
      const SizedBox(height: 12),
      FilledButton(onPressed: busy || loading ? null : () => finish(save: true), child: const Text('Save and continue')),
      TextButton(onPressed: busy ? null : () => finish(save: false), child: const Text('Skip for now')),
    ]),
  );
}
