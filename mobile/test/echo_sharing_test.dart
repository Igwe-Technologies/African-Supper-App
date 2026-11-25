import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/community/echo_cards.dart';
import 'package:sankofa_connect/screens/community.dart';

const _original = 'Original Echo from Salone.\nA new line 🌍';
const _echo = <String, dynamic>{
  'id': 'original',
  'author': 'creator',
  'audience': 'public',
  'allow_card_exports': true,
  'body': 'Previously displayed text.',
  'reposted_by': {'user_id': 'someone-else'},
};
const _share = MethodChannel('dev.fluttercommunity.plus/share');

Future<void> _openShare(WidgetTester tester, SankofaApi api, Json post) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
        body: Builder(
      builder: (context) => FilledButton(
        onPressed: () => shareCommunityPost(context, api, post),
        child: const Text('Open share'),
      ),
    )),
  ));
  await tester.tap(find.text('Open share'));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('shares the current original writing as plain text',
      (tester) async {
    final paths = <String>[];
    final api = SankofaApi(
      baseUrl: 'https://echo.test/api/v1/',
      client: MockClient((request) async {
        final path = request.url.path;
        paths.add(path);
        if (path.endsWith('/activity/')) return http.Response('', 204);
        return http.Response.bytes(
          utf8.encode(jsonEncode({'body': _original})),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final shares = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_share, (call) async {
      shares.add(call);
      return '';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_share, null));

    await _openShare(tester, api, _echo);
    expect(find.text('Share as Echo Card'), findsOneWidget);
    expect(find.text('Share link'), findsOneWidget);

    await tester.tap(find.text('Share written text'));
    await tester.pumpAndSettle();

    expect(paths.first, '/api/v1/social/posts/original/card/');
    expect(shares.single.method, 'share');
    expect(shares.single.arguments['text'], _original);
    await tester.pumpWidget(const SizedBox());
    api.dispose();
  });

  testWidgets('limits writing exports to the creator or allowed viewers',
      (tester) async {
    final api = SankofaApi(baseUrl: 'https://echo.test/api/v1/');
    await _openShare(tester, api, {..._echo, 'allow_card_exports': false});
    expect(find.text('Share link'), findsOneWidget);
    expect(find.text('Share written text'), findsNothing);
    expect(find.text('Share as Echo Card'), findsNothing);
    await tester.pumpWidget(const SizedBox());

    api.me = {'id': 'creator'};
    await _openShare(tester, api,
        {..._echo, 'audience': 'private', 'allow_card_exports': false});
    expect(find.text('Share written text'), findsOneWidget);
    expect(find.text('Share as Echo Card'), findsOneWidget);
    expect(find.text('Share link'), findsNothing);
    expect(find.text('Send in chat'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    api.dispose();
  });

  test('renders full written pages as 4:5 PNG images', () async {
    final body = List.filled(65, '$_original\n').join();
    final source = {
      'body': body,
      'creator': {'display_name': 'Original Creator', 'username': 'original'},
      'created_at': '2026-11-25T11:00:00Z',
    };
    final pages = splitEchoCardText(body);
    final images =
        await renderEchoCards(source, EchoCardDesign.cream, includeDate: true);
    expect(pages.join(), body);
    expect(images, hasLength(pages.length));
    expect(images.length, greaterThan(1));
    for (final image in images) {
      expect(image.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      final png = image.buffer.asByteData(image.offsetInBytes);
      expect([png.getUint32(16), png.getUint32(20)], [900, 1125]);
    }
    final single = await renderEchoCards(
        {...source, 'body': _original}, EchoCardDesign.cream,
        includeDate: true);
    final other = await renderEchoCards(
        {...source, 'body': 'Different writing.'}, EchoCardDesign.cream,
        includeDate: true);
    expect(other.single, isNot(orderedEquals(single.single)));
  });
}
