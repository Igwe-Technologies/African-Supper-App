// Sprint 0 smoke test: verifies the app boots and the 5-tab navigation
// shell (Home | Chats | Market | Wallet | Profile) renders correctly.

import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/main.dart';

void main() {
  testWidgets('App boots and shows the 5-tab bottom navigation shell', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const SankofaConnectApp());
    await tester.pumpAndSettle();

    // Home tab content should be visible by default.
    expect(find.text('Sankofa Connect'), findsWidgets);

    // All 5 bottom nav destinations are present.
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Chats'), findsOneWidget);
    expect(find.text('Market'), findsOneWidget);
    expect(find.text('Wallet'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);

    // Tapping Wallet tab navigates to the Wallet placeholder screen.
    await tester.tap(find.text('Wallet'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Digital wallet, P2P transfers and virtual gifts will be '
        'implemented in the Wallet & Ledger sprint, backed by an '
        'auditable transaction ledger.',
      ),
      findsOneWidget,
    );
  });
}
