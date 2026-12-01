import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/branding.dart';
import 'package:sankofa_connect/community/echo_cards.dart';
import 'package:sankofa_connect/community/gallery.dart';
import 'package:sankofa_connect/screens/community.dart';

void main() {
  testWidgets(
      'writing spans numbered Echo cards without dropping Unicode or newlines',
      (tester) async {
    final text =
        List.filled(90, 'An Echo from Salone 🌍. café e\u0301\n').join();
    final parts = splitEchoCardText(text);
    expect(parts.length, greaterThan(1));
    expect(parts.join(), text);
    expect(EchoWords.cardAttribution, 'Originally Echoed on Echo.');
    expect(EchoBrand.tagline, 'Connecting Beyond Our Imaginary Boundaries.');
  });

  testWidgets(
      'ReEcho uses the original ID and updates the visible count and undo action',
      (tester) async {
    final methods = <String>[];
    final api = SankofaApi(
        baseUrl: 'https://echo.test/api/v1/',
        client: MockClient((request) async {
          expect(request.url.path, '/api/v1/social/posts/original/repost/');
          methods.add(request.method);
          return http.Response(
              jsonEncode({'count': request.method == 'POST' ? 1 : 0}), 200);
        }));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PostCard(
      api: api,
      story: false,
      reload: () {},
      post: const {
        'id': 'original',
        'author': 'original-author',
        'audience': 'public',
        'creator': {'display_name': 'Original Author'},
        'reposted_by': {
          'user_id': 'another-account',
          'display_name': 'Michael'
        },
        'body': 'Original writing',
        'repost_count': 0,
      },
    ))));
    expect(find.text('Michael ReEchoed this Echo.'), findsOneWidget);
    expect(find.text('Original Author'), findsOneWidget);
    await tester.tap(find.text('ReEcho'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Undo ReEcho'), findsOneWidget);
    expect(find.textContaining('1 ReEcho'), findsOneWidget);
    await tester.tap(find.byTooltip('Undo ReEcho'));
    await tester.pumpAndSettle();
    expect(find.text('ReEcho'), findsOneWidget);
    expect(methods, ['POST', 'DELETE']);
    await tester.pumpWidget(const SizedBox());
    api.dispose();
  });

  testWidgets(
      'mixed Echo preview opens videos beyond the first four attachments',
      (tester) async {
    final api = SankofaApi(baseUrl: 'https://echo.test/api/v1/');
    var openedVideo = false;
    int? openedPhoto;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Center(
                child: SizedBox(
      width: 480,
      child: CommunityMedia(
          api: api,
          cachePublic: false,
          media: [
            for (var index = 0; index < 6; index++)
              {'kind': index == 5 ? 'video' : 'photo'},
          ],
          onVideo: () {
            openedVideo = true;
          },
          onPhoto: (index) {
            openedPhoto = index;
          }),
    )))));
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.tap(find.text('+2'));
    expect(openedVideo, isTrue);
    expect(openedPhoto, 3);
    await tester.pumpWidget(const SizedBox());
    api.dispose();
  });

  test('branded and previously shared links resolve to the same Echo', () {
    final api = SankofaApi(baseUrl: 'https://echo.test/api/v1/');
    const id = '11111111-2222-3333-4444-555555555555';
    expect(sharedPostId(Uri.parse(postLink(api, id)), api), id);
    expect(
        sharedPostId(Uri.parse('https://echo.test/community/posts/$id/'), api),
        id);
    expect(sharedPostId(Uri.parse('sankofa://post/$id'), api), id);
    expect(
        sharedPostId(
            Uri.parse('https://somewhere.test/community/echoes/$id/'), api),
        isNull);
    api.dispose();
  });
}
