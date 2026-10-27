import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/screens/community.dart';
import 'package:sankofa_connect/ui.dart';

void main() {
  testWidgets('post composer defaults private and preserves backend contract',
      (t) async {
    Json? saved;
    final api = SankofaApi(
        baseUrl: 'https://sankofa.test/api/v1/',
        client: MockClient((r) async {
          return http.Response('{}', 201);
        }));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (c) => TextButton(
                    onPressed: () => edit(c, title: 'Post', fields: const [
                          Field('body', 'Text', max: 4000),
                          Field('audience', 'Audience',
                              initial: 'private', options: audiences)
                        ], save: (d) async {
                          saved = d;
                        }),
                    child: const Text('Compose'))))));
    await t.tap(find.text('Compose'));
    await t.pumpAndSettle();
    expect(find.text('Only me'), findsOneWidget);
    await t.enterText(find.byType(TextFormField), 'Hello community');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(saved, {'body': 'Hello community', 'audience': 'private'});
    api.dispose();
  });
  testWidgets('pagination appends data and retries errors', (t) async {
    var attempts = 0;
    final api = SankofaApi(
        baseUrl: 'https://sankofa.test/api/v1/',
        client: MockClient((r) async {
          attempts++;
          if (attempts == 1)
            return http.Response('{"detail":"Try later"}', 503);
          if (r.url.queryParameters['page'] == '2')
            return http.Response(
                '{"results":[{"id":"2","name":"Second"}],"next":null}', 200);
          return http.Response(
              '{"results":[{"id":"1","name":"First"}],"next":"https://sankofa.test/api/v1/groups/?page=2"}',
              200);
        }));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PageList(
                api: api, path: 'groups/', tile: (p, _) => Text(p['name'])))));
    await t.pumpAndSettle();
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(find.text('First'), findsOneWidget);
    await t.tap(find.text('Load more'));
    await t.pumpAndSettle();
    expect(find.text('First'), findsOneWidget);
    expect(find.text('Second'), findsOneWidget);
    api.dispose();
  });
}
