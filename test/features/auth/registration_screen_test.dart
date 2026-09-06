import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:flutter_app/features/auth/data/auth_provider.dart';
import 'package:flutter_app/features/auth/presentation/otp_screen.dart';
import 'package:flutter_app/features/auth/presentation/registration_screen.dart';

import '../../helpers/test_harness.dart';

void main() {
  setUp(installFakeSecureStorage);

  testWidgets('shows validation errors for empty/invalid phone number', (
    tester,
  ) async {
    final auth = buildTestAuthProvider(
      handler: (request) async => http.Response('{}', 500),
    );

    await tester.pumpWidget(
      wrapWithAuthProvider(
        child: const RegistrationScreen(),
        authProvider: auth,
      ),
    );

    await tester.tap(
      find.widgetWithText(ElevatedButton, 'Send verification code'),
    );
    await tester.pump();

    expect(find.text('Phone number is required'), findsOneWidget);
  });

  testWidgets('rejects a non-E.164 phone number', (tester) async {
    final auth = buildTestAuthProvider(
      handler: (request) async => http.Response('{}', 500),
    );

    await tester.pumpWidget(
      wrapWithAuthProvider(
        child: const RegistrationScreen(),
        authProvider: auth,
      ),
    );

    await tester.enterText(find.byType(TextFormField).first, '0700000000');
    await tester.tap(
      find.widgetWithText(ElevatedButton, 'Send verification code'),
    );
    await tester.pump();

    expect(
      find.text('Enter a valid international number, e.g. +23276000000'),
      findsOneWidget,
    );
  });

  testWidgets(
    'submitting a valid phone number sends OTP request and navigates to OtpScreen',
    (tester) async {
      final auth = buildTestAuthProvider(
        handler: (request) async {
          expect(request.url.path, contains('/auth/register/'));
          return jsonResponse({
            'detail': 'Verification code sent.',
            'phone_number': '+23276000000',
          });
        },
      );

      await tester.pumpWidget(
        wrapWithAuthProvider(
          child: const RegistrationScreen(),
          authProvider: auth,
        ),
      );

      await tester.enterText(find.byType(TextFormField).first, '+23276000000');
      await tester.tap(
        find.widgetWithText(ElevatedButton, 'Send verification code'),
      );
      // Avoid pumpAndSettle: OtpScreen (the destination) starts a 60s
      // periodic cooldown Timer in initState that keeps scheduling
      // frames, so pumpAndSettle would never observe "settled". A fixed
      // number of pumps is enough to flush the mocked HTTP future and
      // the page-route transition.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(OtpScreen), findsOneWidget);
    },
  );

  testWidgets('surfaces a backend error message (e.g. already registered)', (
    tester,
  ) async {
    final auth = buildTestAuthProvider(
      handler: (request) async => jsonResponse({
        'detail':
            'This phone number is already registered. Please log in instead.',
        'code': 'already_registered',
      }, statusCode: 409),
    );

    await tester.pumpWidget(
      wrapWithAuthProvider(
        child: const RegistrationScreen(),
        authProvider: auth,
      ),
    );

    await tester.enterText(find.byType(TextFormField).first, '+23276000000');
    await tester.tap(
      find.widgetWithText(ElevatedButton, 'Send verification code'),
    );
    await tester.pumpAndSettle();

    expect(
      find.text(
        'This phone number is already registered. Please log in instead.',
      ),
      findsOneWidget,
    );
    expect(auth.status, isNot(AuthStatus.authenticated));
  });
}
