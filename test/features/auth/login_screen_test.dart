import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:flutter_app/features/auth/data/auth_provider.dart';
import 'package:flutter_app/features/auth/presentation/login_screen.dart';
import 'package:flutter_app/features/auth/presentation/otp_screen.dart';
import 'package:flutter_app/features/auth/presentation/password_recovery_screen.dart';

import '../../helpers/test_harness.dart';

void main() {
  setUp(installFakeSecureStorage);

  testWidgets(
    'password login with correct credentials authenticates the user',
    (tester) async {
      final auth = buildTestAuthProvider(
        handler: (request) async {
          expect(request.url.path, contains('/auth/login/'));
          return jsonResponse(sampleAuthSessionJson());
        },
      );

      await tester.pumpWidget(
        wrapWithAuthProvider(child: const LoginScreen(), authProvider: auth),
      );

      await tester.enterText(find.byType(TextFormField).at(0), '+23276000000');
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'Correct-Horse-42!',
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Log in'));
      await tester.pumpAndSettle();

      expect(auth.status, AuthStatus.authenticated);
      expect(auth.user?.phoneNumber, '+23276000000');
    },
  );

  testWidgets(
    'shows a generic error for invalid credentials without leaking which field was wrong',
    (tester) async {
      final auth = buildTestAuthProvider(
        handler: (request) async => jsonResponse({
          'detail': 'Incorrect phone number or password.',
          'code': 'invalid_credentials',
        }, statusCode: 401),
      );

      await tester.pumpWidget(
        wrapWithAuthProvider(child: const LoginScreen(), authProvider: auth),
      );

      await tester.enterText(find.byType(TextFormField).at(0), '+23276000000');
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'wrong-password',
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Log in'));
      await tester.pumpAndSettle();

      expect(find.text('Incorrect phone number or password.'), findsOneWidget);
      expect(auth.status, isNot(AuthStatus.authenticated));
    },
  );

  testWidgets('shows a reactivate action when the account is deactivated', (
    tester,
  ) async {
    final auth = buildTestAuthProvider(
      handler: (request) async => jsonResponse({
        'detail': 'This account has been deactivated.',
        'code': 'account_deactivated',
      }, statusCode: 403),
    );

    await tester.pumpWidget(
      wrapWithAuthProvider(child: const LoginScreen(), authProvider: auth),
    );

    await tester.enterText(find.byType(TextFormField).at(0), '+23276000000');
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'Correct-Horse-42!',
    );
    await tester.tap(find.widgetWithText(ElevatedButton, 'Log in'));
    await tester.pumpAndSettle();

    expect(find.text('This account has been deactivated.'), findsOneWidget);
    expect(find.text('Reactivate my account'), findsOneWidget);
  });

  testWidgets(
    'switching to email channel updates the identifier field validation',
    (tester) async {
      final auth = buildTestAuthProvider(
        handler: (request) async => http.Response('{}', 500),
      );

      await tester.pumpWidget(
        wrapWithAuthProvider(child: const LoginScreen(), authProvider: auth),
      );

      await tester.tap(find.text('Email'));
      await tester.pump();
      await tester.enterText(find.byType(TextFormField).at(0), 'not-an-email');
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'Correct-Horse-42!',
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Log in'));
      await tester.pump();

      expect(find.text('Enter a valid email address'), findsOneWidget);
    },
  );

  testWidgets('switching to OTP method and submitting navigates to OtpScreen', (
    tester,
  ) async {
    final auth = buildTestAuthProvider(
      handler: (request) async => jsonResponse({
        'detail':
            'If this phone number is registered, a verification code has been sent.',
      }),
    );

    await tester.pumpWidget(
      wrapWithAuthProvider(child: const LoginScreen(), authProvider: auth),
    );

    await tester.tap(find.text('Log in with a code instead'));
    await tester.pump();
    await tester.enterText(find.byType(TextFormField).first, '+23276000000');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Send code'));
    // Avoid pumpAndSettle: OtpScreen keeps a periodic 60s cooldown
    // Timer alive, which would prevent pumpAndSettle from ever
    // observing a settled frame tree.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(OtpScreen), findsOneWidget);
  });

  testWidgets(
    'tapping "Forgot password?" navigates to PasswordRecoveryScreen',
    (tester) async {
      final auth = buildTestAuthProvider(
        handler: (request) async => http.Response('{}', 500),
      );

      await tester.pumpWidget(
        wrapWithAuthProvider(child: const LoginScreen(), authProvider: auth),
      );

      await tester.tap(find.text('Forgot password?'));
      await tester.pumpAndSettle();

      expect(find.byType(PasswordRecoveryScreen), findsOneWidget);
    },
  );
}
