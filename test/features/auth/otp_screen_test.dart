import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:flutter_app/features/auth/data/auth_provider.dart';
import 'package:flutter_app/features/auth/presentation/otp_screen.dart';

import '../../helpers/test_harness.dart';

void main() {
  setUp(installFakeSecureStorage);

  testWidgets('validates the code field before submitting', (tester) async {
    final auth = buildTestAuthProvider(
      handler: (request) async => http.Response('{}', 500),
    );

    await tester.pumpWidget(
      wrapWithAuthProvider(
        child: const OtpScreen(
          purpose: OtpPurpose.phoneLogin,
          phoneNumber: '+23276000000',
        ),
        authProvider: auth,
      ),
    );

    await tester.tap(find.widgetWithText(ElevatedButton, 'Verify'));
    await tester.pump();

    expect(find.text('Enter the verification code'), findsOneWidget);
  });

  testWidgets('correct code verifies and authenticates via phone OTP login', (
    tester,
  ) async {
    final auth = buildTestAuthProvider(
      handler: (request) async {
        expect(request.url.path, contains('/auth/otp/verify/'));
        return jsonResponse(sampleAuthSessionJson());
      },
    );

    await tester.pumpWidget(
      wrapWithAuthProvider(
        child: const OtpScreen(
          purpose: OtpPurpose.phoneLogin,
          phoneNumber: '+23276000000',
        ),
        authProvider: auth,
      ),
    );

    await tester.enterText(find.byType(TextFormField).first, '123456');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Verify'));
    // Deliberately avoid pumpAndSettle here: OtpScreen keeps a 60s
    // periodic cooldown Timer alive for as long as it stays mounted, so
    // pumpAndSettle (which loops on `hasScheduledFrame`, and the timer's
    // per-second setState keeps re-scheduling frames) would never settle.
    // A couple of plain pumps is enough to flush the mocked HTTP
    // Future and the resulting rebuild.
    await tester.pump();
    await tester.pump();

    expect(auth.status, AuthStatus.authenticated);
  });

  testWidgets('shows attempts_remaining on wrong code', (tester) async {
    final auth = buildTestAuthProvider(
      handler: (request) async => jsonResponse({
        'detail': 'Incorrect code. 3 attempt(s) remaining.',
        'code': 'otp_invalid',
        'attempts_remaining': 3,
      }, statusCode: 400),
    );

    await tester.pumpWidget(
      wrapWithAuthProvider(
        child: const OtpScreen(
          purpose: OtpPurpose.phoneLogin,
          phoneNumber: '+23276000000',
        ),
        authProvider: auth,
      ),
    );

    await tester.enterText(find.byType(TextFormField).first, '000000');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Verify'));
    await tester.pump();
    await tester.pump();

    expect(
      find.text('Incorrect code. 3 attempt(s) remaining.'),
      findsOneWidget,
    );
    expect(auth.status, isNot(AuthStatus.authenticated));
  });

  testWidgets('resend button is disabled during the 60s cooldown window', (
    tester,
  ) async {
    final auth = buildTestAuthProvider(
      handler: (request) async => http.Response('{}', 500),
    );

    await tester.pumpWidget(
      wrapWithAuthProvider(
        child: const OtpScreen(
          purpose: OtpPurpose.phoneLogin,
          phoneNumber: '+23276000000',
        ),
        authProvider: auth,
      ),
    );
    await tester.pump();

    expect(find.textContaining('Resend code in'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Resend code'), findsNothing);
  });
}
