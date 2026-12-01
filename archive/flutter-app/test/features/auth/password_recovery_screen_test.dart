import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:flutter_app/features/auth/presentation/password_recovery_screen.dart';

import '../../helpers/test_harness.dart';

void main() {
  setUp(installFakeSecureStorage);

  testWidgets(
    'requests a reset code then confirms with new password, showing the done step',
    (tester) async {
      var requestCalled = false;
      var confirmCalled = false;

      final auth = buildTestAuthProvider(
        handler: (request) async {
          if (request.url.path.contains('/password/reset/request/')) {
            requestCalled = true;
            return jsonResponse({
              'detail':
                  'If this phone number is registered, a reset code has been sent.',
            });
          }
          if (request.url.path.contains('/password/reset/confirm/')) {
            confirmCalled = true;
            return jsonResponse({
              'detail': 'Password reset successful. Please log in again.',
            });
          }
          return http.Response('{}', 500);
        },
      );

      await tester.pumpWidget(
        wrapWithAuthProvider(
          child: const PasswordRecoveryScreen(),
          authProvider: auth,
        ),
      );

      // Step 1: request code.
      await tester.enterText(find.byType(TextFormField).first, '+23276000000');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Send reset code'));
      await tester.pumpAndSettle();

      expect(requestCalled, isTrue);
      expect(find.text('Enter code and new password'), findsOneWidget);

      // Step 2: confirm with code + new password.
      await tester.enterText(find.byType(TextFormField).at(0), '123456');
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'Battery-Staple-99!',
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Reset password'));
      await tester.pumpAndSettle();

      expect(confirmCalled, isTrue);
      expect(find.text('Password reset successful'), findsOneWidget);
    },
  );

  testWidgets('validates new password length on the confirm step', (
    tester,
  ) async {
    final auth = buildTestAuthProvider(
      handler: (request) async => jsonResponse({
        'detail':
            'If this phone number is registered, a reset code has been sent.',
      }),
    );

    await tester.pumpWidget(
      wrapWithAuthProvider(
        child: const PasswordRecoveryScreen(),
        authProvider: auth,
      ),
    );

    await tester.enterText(find.byType(TextFormField).first, '+23276000000');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Send reset code'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), '123456');
    await tester.enterText(find.byType(TextFormField).at(1), 'short');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Reset password'));
    await tester.pump();

    expect(
      find.text('Password must be at least 10 characters'),
      findsOneWidget,
    );
  });

  testWidgets('surfaces an invalid/expired code error on the confirm step', (
    tester,
  ) async {
    final auth = buildTestAuthProvider(
      handler: (request) async {
        if (request.url.path.contains('/password/reset/request/')) {
          return jsonResponse({
            'detail':
                'If this phone number is registered, a reset code has been sent.',
          });
        }
        return jsonResponse({
          'detail': 'This code has expired. Please request a new one.',
          'code': 'otp_invalid',
        }, statusCode: 400);
      },
    );

    await tester.pumpWidget(
      wrapWithAuthProvider(
        child: const PasswordRecoveryScreen(),
        authProvider: auth,
      ),
    );

    await tester.enterText(find.byType(TextFormField).first, '+23276000000');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Send reset code'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), '123456');
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'Battery-Staple-99!',
    );
    await tester.tap(find.widgetWithText(ElevatedButton, 'Reset password'));
    await tester.pumpAndSettle();

    expect(
      find.text('This code has expired. Please request a new one.'),
      findsOneWidget,
    );
  });
}
