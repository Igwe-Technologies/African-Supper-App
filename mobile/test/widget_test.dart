import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sankofa_connect/main.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/branding.dart';

void main() {
  testWidgets('Starts at sign in, without requesting contacts', (tester) async {
    final api = SankofaApi(baseUrl: "https://sankofa.test/api/v1/");
    await tester.pumpWidget(SankofaApp(api: api));
    await tester.pumpAndSettle();
    expect(
        find.byWidgetPredicate(
            (widget) => widget is EchoLogo && widget.wordmark),
        findsOneWidget);
    expect(find.text(EchoBrand.tagline), findsOneWidget);
    expect(find.text('Email address'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
  });
}
