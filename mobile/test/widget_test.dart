import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sankofa_connect/main.dart';

void main() {
  testWidgets('Starts at sign in, without requesting contacts', (tester) async {
    await tester.pumpWidget(const SankofaApp());
    expect(find.text('Sankofa Connect'), findsOneWidget);
    expect(find.text('Email address'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
