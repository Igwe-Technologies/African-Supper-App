import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';
import '../api.dart';
import '../language.dart';
import '../auth/password_requirements.dart';
import '../ui.dart';
import 'about.dart';
import 'phone_contacts.dart';
import 'people.dart';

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
  bool showPassword = false, slow = false;
  String mode = 'password';
  String? error, signupRequestId;
  Timer? slowHint, resendTicker;
  DateTime? resendAt;
  int get resendSeconds =>
      ((resendAt?.difference(DateTime.now()).inMilliseconds ?? 0) / 1000)
          .ceil()
          .clamp(0, 60)
          .toInt();

  Future<void> requestCode() async {
    await widget.api.request(
      email ? 'auth/email/otp/request/' : 'auth/otp/request/',
      method: 'POST',
      data: {email ? 'email' : 'phone_number': phone.text.trim()},
      auth: false,
    );
    if (!mounted) return;
    resendTicker?.cancel();
    setState(() {
      sent = true;
      code.clear();
      resendAt = DateTime.now().add(const Duration(seconds: 60));
    });
    resendTicker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (resendSeconds == 0) timer.cancel();
      if (mounted) setState(() {});
    });
  }

  Future<void> resend() async {
    if (busy || resendSeconds != 0) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await requestCode();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(widget.api.warmUp());
  }

  @override
  void dispose() {
    slowHint?.cancel();
    resendTicker?.cancel();
    phone.dispose();
    password.dispose();
    code.dispose();
    super.dispose();
  }

  void credentialsChanged(String _) {
    if (signupRequestId != null || error != null) {
      setState(() {
        signupRequestId = null;
        error = null;
      });
    }
  }

  String? inputError() {
    final address = phone.text.trim();
    if (address.isEmpty)
      return email ? 'Enter your email address.' : 'Enter your phone number.';
    if (email && !RegExp(r'^[^@\s]+@[^@\s]+$').hasMatch(address)) {
      return 'Enter a complete email address, such as you@example.com.';
    }
    if (!email) {
      final formatted = address.replaceAll(RegExp(r'[\s().-]'), '');
      if (!RegExp(r'^(?:\+|00)[1-9][0-9]{7,14}$').hasMatch(formatted)) {
        return 'Include the country code, such as +232 for Sierra Leone.';
      }
    }
    if (mode == 'register') return passwordRequirementsError(password.text);
    if (mode == 'password' && password.text.trim().isEmpty)
      return 'Enter your password.';
    if (sent && !RegExp(r'^\d{6}$').hasMatch(code.text))
      return 'Enter all six verification digits.';
    return null;
  }

  Future<void> submit() async {
    if (busy) return;
    final validation = inputError();
    if (validation != null) {
      setState(() => error = validation);
      return;
    }
    setState(() {
      busy = true;
      slow = false;
      error = null;
    });
    slowHint = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => slow = true);
    });
    try {
      final identity = {email ? 'email' : 'phone_number': phone.text.trim()};
      if (mode == 'register') {
        final requestId = signupRequestId ??= const Uuid().v4();
        await widget.api.authenticate(
          email ? 'auth/email/register/' : 'auth/phone/register/',
          {...identity, 'password': password.text, 'request_id': requestId},
          newAccount: true,
        );
      } else if (mode == 'otp' && !sent) {
        await requestCode();
      } else {
        await widget.api.authenticate(
          mode == 'otp'
              ? (email ? 'auth/email/otp/verify/' : 'auth/otp/verify/')
              : (email ? 'auth/email/login/' : 'auth/login/'),
          {
            ...identity,
            if (mode == 'password') 'password': password.text,
            if (mode == 'otp') 'code': code.text.trim(),
          },
        );
      }
      if (!mounted) return;
      if (mode != 'otp' || widget.api.signedIn) {
        password.clear();
        code.clear();
      }
    } catch (e) {
      if (mounted)
        setState(() {
          error = mode == 'register' && e is ApiException && e.isConnectionIssue
              ? 'We couldn’t confirm your signup yet. Tap Retry signup to continue with the same details.'
              : '$e';
        });
    } finally {
      slowHint?.cancel();
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> emailReset() async {
    String address = '';
    final ok = await edit(context,
        title: 'Recover your account',
        action: 'Send reset code',
        description:
            'Use an email you previously verified on this account. Email delivery must be enabled by ${EchoBrand.name}.',
        fields: const [
          Field('email', 'Verified email address',
              type: TextInputType.emailAddress)
        ], save: (d) async {
      address = d['email'];
      await widget.api.request('auth/email/password/reset/request/',
          method: 'POST', data: d, auth: false);
    });
    if (!ok || !mounted) return;
    await edit(context, title: 'Reset password', fields: const [
      Field('code', 'Six-digit email code', otp: true),
      Field('new_password', 'New password',
          secret: true, newPassword: true, max: 128)
    ], save: (d) async {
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
      Field('code', 'SMS code', otp: true),
      Field('new_password', 'New password',
          secret: true, newPassword: true, max: 128)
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
        fields: const [Field('code', 'SMS verification code', otp: true)],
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
        resendTicker?.cancel();
        resendAt = null;
        mode = v;
        sent = false;
        email = true;
        error = null;
        signupRequestId = null;
        showPassword = false;
        code.clear();
        password.clear();
      });
  @override
  Widget build(BuildContext c) => Scaffold(
      body: SafeArea(
          child: Center(
              child: SingleChildScrollView(
                  padding: const EdgeInsets.all(EchoSpace.xl),
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color:
                                    Theme.of(c).colorScheme.secondaryContainer,
                                borderRadius: BorderRadius.circular(
                                    EchoSpace.sheetRadius),
                              ),
                              child: Column(children: [
                                const EchoLogo(size: 118, wordmark: true),
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                      EchoSpace.lg,
                                      0,
                                      EchoSpace.lg,
                                      EchoSpace.lg),
                                  child: Text(EchoBrand.tagline,
                                      textAlign: TextAlign.center,
                                      style: Theme.of(c)
                                          .textTheme
                                          .labelLarge
                                          ?.copyWith(
                                              color: Theme.of(c)
                                                  .colorScheme
                                                  .onSecondaryContainer)),
                                ),
                              ]),
                            ),
                            const SizedBox(height: EchoSpace.xl),
                            if (mode == 'register')
                              Wrap(alignment: WrapAlignment.center, children: [
                                TextButton(
                                    onPressed: () => go(
                                        c,
                                        const EchoPolicyPage(
                                            document: 'privacy',
                                            title: 'Privacy Policy')),
                                    child: const Text('Privacy Policy')),
                                TextButton(
                                    onPressed: () => go(
                                        c,
                                        const EchoPolicyPage(
                                            document: 'terms',
                                            title: 'Terms and Conditions')),
                                    child: const Text('Terms and Conditions')),
                              ]),
                            Text(
                                mode == 'register'
                                    ? 'Create your account'
                                    : mode == 'otp'
                                        ? (sent
                                            ? 'Enter your code'
                                            : 'Sign in with a code')
                                        : 'Welcome back',
                                style: Theme.of(c)
                                    .textTheme
                                    .headlineSmall
                                    ?.copyWith(
                                        color:
                                            Theme.of(c).colorScheme.primary)),
                            const SizedBox(height: 20),
                            TextField(
                                controller: phone,
                                autofillHints: email
                                    ? const [AutofillHints.email]
                                    : const [AutofillHints.telephoneNumber],
                                enabled: !busy && !sent,
                                onChanged: credentialsChanged,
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
                            if (mode == 'password' || mode == 'register')
                              TextField(
                                  controller: password,
                                  autofillHints: mode == 'register'
                                      ? const [AutofillHints.newPassword]
                                      : const [AutofillHints.password],
                                  enabled: !busy,
                                  obscureText: !showPassword,
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  onChanged: credentialsChanged,
                                  onSubmitted: (_) => submit(),
                                  decoration: InputDecoration(
                                      labelText: 'Password',
                                      suffixIcon: IconButton(
                                        tooltip: showPassword
                                            ? 'Hide password'
                                            : 'Show password',
                                        onPressed: () => setState(
                                            () => showPassword = !showPassword),
                                        icon: Icon(showPassword
                                            ? Icons.visibility_off_outlined
                                            : Icons.visibility_outlined),
                                      ))),
                            if (sent)
                              Padding(
                                  padding: const EdgeInsets.only(top: 16),
                                  child: TextField(
                                      controller: code,
                                      enabled: !busy,
                                      keyboardType: TextInputType.number,
                                      inputFormatters: [
                                        FilteringTextInputFormatter.digitsOnly
                                      ],
                                      maxLength: 6,
                                      onSubmitted: (_) => submit(),
                                      autofillHints: const [
                                        AutofillHints.oneTimeCode
                                      ],
                                      decoration: const InputDecoration(
                                          labelText:
                                              'Six-digit verification code',
                                          helperText:
                                              'Use the latest code sent to your device.'))),
                            if (mode == 'register')
                              PasswordRequirements(controller: password),
                            if (error != null)
                              Note(error!, tone: NoteTone.error),
                            if (busy)
                              const LinearProgressIndicator(
                                  semanticsLabel: 'Submitting'),
                            if (busy && slow)
                              const Padding(
                                padding: EdgeInsets.only(top: 12),
                                child: Text(
                                    '${EchoBrand.name} is taking longer to respond. Waiting for the server to confirm your request.'),
                              ),
                            const SizedBox(height: 20),
                            FilledButton(
                                onPressed: busy ? null : submit,
                                child: Text(busy
                                    ? (mode == 'register'
                                        ? 'Creating account…'
                                        : 'Connecting…')
                                    : mode == 'password'
                                        ? 'Sign in'
                                        : mode == 'register'
                                            ? (signupRequestId != null &&
                                                    error != null
                                                ? 'Retry signup'
                                                : 'Create account')
                                            : !sent
                                                ? 'Send verification code'
                                                : 'Verify and sign in')),
                            if (sent)
                              Wrap(alignment: WrapAlignment.center, children: [
                                TextButton(
                                  onPressed:
                                      busy || resendSeconds > 0 ? null : resend,
                                  child: Text(resendSeconds > 0
                                      ? 'Resend in ${resendSeconds}s'
                                      : 'Resend code'),
                                ),
                                TextButton(
                                  onPressed: busy
                                      ? null
                                      : () => setState(() {
                                            sent = false;
                                            code.clear();
                                          }),
                                  child: Text(
                                      email ? 'Change email' : 'Change number'),
                                ),
                              ]),
                            if (!sent)
                              TextButton(
                                  onPressed: busy
                                      ? null
                                      : () => setState(() {
                                            email = !email;
                                            signupRequestId = null;
                                            error = null;
                                            phone.clear();
                                          }),
                                  child: Text(email
                                      ? 'Use phone number'
                                      : 'Use email address')),
                            if (mode == 'password')
                              TextButton(
                                  onPressed: busy ? null : emailReset,
                                  child: const Text(
                                      'Recover using verified email')),
                            if (const bool.fromEnvironment(
                                    'ENABLE_PHONE_AUTH') &&
                                mode == 'password')
                              TextButton(
                                  onPressed: busy ? null : reset,
                                  child: const EchoLabel('Forgot password?')),
                            if (const bool.fromEnvironment('ENABLE_PHONE_AUTH'))
                              TextButton(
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
                              if (const bool.fromEnvironment(
                                  'ENABLE_PHONE_AUTH'))
                                TextButton(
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
                                'This device can restore your sign-in. Echo checks saved contacts only when you choose to.',
                                style: TextStyle(fontSize: 12),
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
  bool contactsStep = false;
  bool privacyLoading = false;
  bool privacySaving = false;
  bool matching = false;
  bool discoverableByPhone = false;
  List<Json>? phoneMatches;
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
      if (mounted)
        setState(() => error =
            'Couldn’t load your current names. You can enter a new name or skip.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> finish({required bool save}) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final handle = username.text.trim();
      if (save && (handle.isNotEmpty || name.text.trim().isNotEmpty)) {
        await widget.api.request('profiles/me/', method: 'PATCH', data: {
          if (name.text.trim().isNotEmpty) 'display_name': name.text.trim(),
          if (handle.isNotEmpty) 'username': handle,
        });
      }
      if (!mounted) return;
      setState(() {
        contactsStep = true;
        privacyLoading = true;
      });
      try {
        final privacy = obj(await widget.api.request('profiles/me/privacy/'));
        if (mounted) {
          setState(() =>
              discoverableByPhone = privacy['discoverable_by_phone'] == true);
        }
      } catch (_) {
        if (mounted) {
          setState(() => error =
              'Couldn’t load your phone-discovery setting. You can change it later under Privacy.');
        }
      } finally {
        if (mounted) setState(() => privacyLoading = false);
      }
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> completeSetup() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.api.finishProfileSetup();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> setPhoneDiscovery(bool value) async {
    setState(() {
      privacySaving = true;
      error = null;
    });
    try {
      final privacy = obj(await widget.api.request(
        'profiles/me/privacy/',
        method: 'PATCH',
        data: {'discoverable_by_phone': value},
      ));
      if (mounted) {
        setState(() =>
            discoverableByPhone = privacy['discoverable_by_phone'] == true);
      }
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => privacySaving = false);
    }
  }

  Future<void> findContacts() async {
    setState(() {
      matching = true;
      error = null;
    });
    await attempt(context, () async {
      final matches = await findPhoneContacts(context, widget.api);
      if (mounted && matches != null) setState(() => phoneMatches = matches);
    });
    if (mounted) setState(() => matching = false);
  }

  @override
  void dispose() {
    name.dispose();
    username.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => contactsStep
      ? Frame(
          title: 'Find people on Echo',
          child: ListView(padding: const EdgeInsets.all(24), children: [
            const Center(child: EchoLogo(size: 68)),
            const SizedBox(height: 16),
            const Text(
                'Find people from your saved phone contacts and start a chat. This is optional; you can also do it later from New chat.',
                textAlign: TextAlign.center),
            const SizedBox(height: 16),
            const Note(
                'Echo checks contacts only after you choose Find saved contacts and grant phone permission. Phone numbers are matched once and your address book and contact names are not stored. Only people who allow phone discovery and messages can appear.'),
            if (privacyLoading) const LinearProgressIndicator(),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Let people find me by phone number'),
              subtitle: const Text(
                  'Off by default. When on, people who saved your linked number may find you and start a chat if your message settings allow it. Change this anytime in Privacy.'),
              value: discoverableByPhone,
              onChanged: privacyLoading || privacySaving || busy
                  ? null
                  : setPhoneDiscovery,
            ),
            if (supportsPhoneContacts)
              OutlinedButton.icon(
                onPressed: matching || busy ? null : findContacts,
                icon: const Icon(Icons.contacts_outlined),
                label: Text(matching
                    ? 'Checking saved contacts…'
                    : 'Find saved contacts'),
              )
            else
              const Text(
                  'Saved-contact matching is available on Android and iOS.'),
            if (matching) const LinearProgressIndicator(),
            if (phoneMatches case final List<Json> matches) ...[
              const SizedBox(height: 12),
              Text(matches.isEmpty
                  ? 'No eligible Echo contacts found.'
                  : 'People you can chat with (${matches.length})'),
              for (final person in matches)
                Card(
                  child: ListTile(
                    leading: PhotoAvatar(api: widget.api, person: person),
                    title: Text(personName(person)),
                    subtitle: Text('@${person['username']}'),
                    trailing: const Icon(Icons.chat_bubble_outline),
                    onTap: busy
                        ? null
                        : () => startChat(context, widget.api, person),
                  ),
                ),
            ],
            if (error != null) Note(error!, tone: NoteTone.error),
            const SizedBox(height: 12),
            FilledButton(
                onPressed: busy ? null : completeSetup,
                child: Text(phoneMatches == null
                    ? 'Skip contacts and continue'
                    : 'Continue to Echo')),
          ]),
        )
      : Frame(
          title: 'Set up your profile',
          child: ListView(padding: const EdgeInsets.all(24), children: [
            const Center(child: EchoLogo(size: 68)),
            const SizedBox(height: 8),
            const Text(EchoBrand.tagline, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            const Note(
                'Choose how your name appears and the @username people can search for. You can change both later.'),
            if (loading) const LinearProgressIndicator(),
            TextField(
                controller: name,
                enabled: !busy && !loading,
                maxLength: 50,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Display name')),
            TextField(
                controller: username,
                enabled: !busy && !loading,
                maxLength: 20,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                    labelText: 'Username',
                    prefixText: '@',
                    helperText: '3–20 letters, numbers or underscores')),
            if (error != null) Note(error!, tone: NoteTone.error),
            const SizedBox(height: 12),
            FilledButton(
                onPressed: busy || loading ? null : () => finish(save: true),
                child: const Text('Save and continue')),
            TextButton(
                onPressed: busy ? null : () => finish(save: false),
                child: const Text('Skip for now')),
          ]),
        );
}
