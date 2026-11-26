import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/main.dart';
import 'package:sankofa_connect/screens/chat.dart';
import 'package:sankofa_connect/screens/community.dart';
import 'package:sankofa_connect/ui.dart';

void main() {
  for (final width in [320.0, 360.0, 390.0, 430.0]) {
    for (final scale in [1.0, 1.8]) {
      testWidgets(
          'five Echo actions share one row at ${width.toInt()} px and $scale scale',
          (tester) async {
        tester.view.physicalSize = Size(width, 740);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final api = SankofaApi(baseUrl: 'https://echo.test/api/v1/')
          ..me = {'id': 'viewer'};
        await tester.pumpWidget(MaterialApp(
          theme: scale == 1.0 ? AppTheme.light : AppTheme.dark,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
              body: SingleChildScrollView(
                  child: PostCard(
            api: api,
            post: const {
              'id': 'echo',
              'author': 'another-user',
              'body': 'A compact Echo',
              'audience': 'public',
              'saved_by_me': false,
              'reposted_by_me': false,
              'creator': {
                'display_name': 'Aminata',
                'username': 'aminata_demo'
              },
              'created_at': '2026-11-26T01:00:00Z',
            },
            reload: () {},
          ))),
        ));
        await tester.pumpAndSettle();
        final actions = ['Like', 'Comment', 'ReEcho', 'Share', 'Save']
            .map((name) => tester.getRect(find.byTooltip(name)))
            .toList();
        expect(actions.map((r) => r.top).toSet(), hasLength(1));
        expect(actions.map((r) => r.bottom).toSet(), hasLength(1));
        expect(actions.every((r) => r.width >= 48 && r.height >= 48), isTrue);
        for (var i = 1; i < actions.length; i++) {
          expect(actions[i].left, closeTo(actions[i - 1].right, .01));
        }
        if (width == 430 && scale == 1.0) {
          expect(find.text('Comment'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        api.dispose();
      });
    }
  }

  testWidgets('private Echo does not offer redistribution or external sharing',
      (tester) async {
    final api = SankofaApi(baseUrl: 'https://echo.test/api/v1/')
      ..me = {'id': 'viewer'};
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PostCard(
      api: api,
      post: const {
        'id': 'echo',
        'author': 'another-user',
        'body': 'Private Echo',
        'audience': 'private',
        'saved_by_me': false,
        'creator': {'display_name': 'Aminata'}
      },
      reload: () {},
    ))));
    expect(find.byTooltip('ReEcho'), findsNothing);
    expect(find.byTooltip('Share'), findsNothing);
    expect(find.byTooltip('Save'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
  });

  testWidgets('compact navigation and composer fit a narrow keyboard layout',
      (tester) async {
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = SankofaApi(
      baseUrl: 'https://echo.test/api/v1/',
      client: MockClient((request) async => http.Response(
            request.url.path.endsWith('/profiles/me/')
                ? '{"display_name":"Aminata","username":"aminata_demo","bio":"Based in Salone."}'
                : '{"results":[]}',
            200,
          )),
    )..me = {
        'id': 'viewer',
        'features': {'echo_search_and_saves': true}
      };

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!),
      home: Builder(
          builder: (context) => Scaffold(
                  body: Column(children: [
                TextButton(
                    onPressed: () => go(context,
                        ChatPage(api: api, id: 'chat', title: 'Aminata')),
                    child: const Text('Open chat')),
                Expanded(child: HomePage(api: api)),
              ]))),
    ));
    await tester.pumpAndSettle();
    for (final tab in [1, 3, 4]) {
      await tester.tap(find.byType(NavigationDestination).at(tab));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    // Keeping the active account while navigating preserves the text draft.
    await tester.tap(find.text('Open chat'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetViewInsets);
    await tester.enterText(find.byType(TextField), 'A draft\nwith two lines');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Send message'), findsOneWidget);
    expect(find.byTooltip('Attachments and emoji'), findsOneWidget);
    expect(tester.takeException(), isNull);
    tester.view.resetViewInsets();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open chat'));
    await tester.pumpAndSettle();
    expect(find.text('A draft\nwith two lines'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
  });
}
