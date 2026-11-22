import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phone_numbers_parser/phone_numbers_parser.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/screens/chat.dart';
import 'package:sankofa_connect/screens/groups.dart';
import 'package:sankofa_connect/screens/phone_contacts.dart';

const token = 'a78eddd0-963d-4509-9e1f-408c6b5cddf6';

void main() {
  test('group invitation URLs keep the token in the fragment and reject other websites', () {
    final api = SankofaApi(baseUrl: 'https://sankofa.test/api/v1/');
    final uri = Uri.parse(groupInviteUrl(api, token));
    expect(uri.path, '/groups/join/');
    expect(uri.fragment, token);
    expect(uri.query, isEmpty);
    expect(groupInviteToken(uri, api), token);
    expect(groupInviteToken(Uri.parse('sankofa://group/$token'), api), token);
    expect(groupInviteToken(uri.replace(host: 'other.test'), api), isNull);
    api.dispose();
  });

  test('saved phone numbers are normalized locally with a country code', () {
    expect(exactPhone('076 123456', IsoCode.SL), '+23276123456');
    expect(exactPhone('00232 76 123456', IsoCode.NG), '+23276123456');
    expect(exactPhone('0803 123 4567', IsoCode.NG), '+2348031234567');
    expect(exactPhone('76-ABC', IsoCode.SL), isNull);
  });

  testWidgets('joining a group opens a chat with the voice message control', (tester) async {
    var joins = 0;
    final api = SankofaApi(
      baseUrl: 'https://sankofa.test/api/v1/',
      client: MockClient((request) async {
        if (request.url.path.endsWith('/groups/join-link/')) {
          expect(request.method, 'POST');
          expect(obj(jsonDecode(request.body))['token'], token);
          joins++;
          return http.Response('{"id":"group","name":"Group voice"}', 200);
        }
        return http.Response('{"results":[],"next":null}', 200);
      }),
    );
    await tester.pumpWidget(MaterialApp(home: JoinGroupPage(api: api, token: token)));
    expect(joins, 0);
    await tester.tap(find.text('Join group'));
    await tester.pumpAndSettle();
    expect(joins, 1);
    expect(find.byType(ChatPage), findsOneWidget);
    expect(find.byTooltip('Record voice message'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    api.dispose();
  });
}
