import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:flutter_app/features/auth/presentation/login_screen.dart';
import 'package:flutter_app/features/auth/presentation/registration_screen.dart';
import 'package:flutter_app/features/auth/presentation/welcome_screen.dart';

import '../../helpers/test_harness.dart';

void main() {
  setUp(installFakeSecureStorage);

  testWidgets(
    'shows brand + register + login actions, no demo/guest affordance',
    (tester) async {
      final auth = buildTestAuthProvider(
        handler: (request) async => http.Response('{}', 500),
      );

      await tester.pumpWidget(
        wrapWithAuthProvider(child: const WelcomeScreen(), authProvider: auth),
      );

      expect(find.text('Welcome to Sankofa Connect'), findsOneWidget);
      expect(
        find.widgetWithText(ElevatedButton, 'Create an account'),
        findsOneWidget,
      );
      expect(find.widgetWithText(OutlinedButton, 'Log in'), findsOneWidget);
      // Production-release requirement: no demo/guest/test-account entry point.
      expect(find.textContaining('Demo'), findsNothing);
      expect(find.textContaining('Guest'), findsNothing);
      expect(find.textContaining('Skip'), findsNothing);
    },
  );

  testWidgets('tapping "Create an account" navigates to RegistrationScreen', (
    tester,
  ) async {
    final auth = buildTestAuthProvider(
      handler: (request) async => http.Response('{}', 500),
    );

    await tester.pumpWidget(
      wrapWithAuthProvider(child: const WelcomeScreen(), authProvider: auth),
    );
    await tester.tap(find.widgetWithText(ElevatedButton, 'Create an account'));
    await tester.pumpAndSettle();

    expect(find.byType(RegistrationScreen), findsOneWidget);
  });

  testWidgets('tapping "Log in" navigates to LoginScreen', (tester) async {
    final auth = buildTestAuthProvider(
      handler: (request) async => http.Response('{}', 500),
    );

    await tester.pumpWidget(
      wrapWithAuthProvider(child: const WelcomeScreen(), authProvider: auth),
    );
    await tester.tap(find.widgetWithText(OutlinedButton, 'Log in'));
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);
  });
}
