import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/experience.dart';
import 'package:sankofa_connect/screens/welcome.dart';
import 'package:sankofa_connect/session_store.dart';
import 'package:sankofa_connect/ui.dart';

void main() {
  testWidgets('introduction is skippable on a small display at large text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var finished = false;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: MediaQuery(
        data: const MediaQueryData(
            textScaler: TextScaler.linear(1.6), disableAnimations: true),
        child: EchoIntroduction(finish: () => finished = true),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Find your people'), findsOneWidget);
    await tester.tap(find.text('Skip'));
    expect(finished, isTrue);
    expect(tester.takeException(), isNull);
  });

  test('appearance and completed introduction persist on the device', () async {
    final store = MemorySessionStore();
    final initial = EchoExperience(store);
    await initial.load();
    expect(initial.introduced, isFalse);
    initial.chooseTheme(ThemeMode.dark);
    initial.chooseDataSaver(true);
    initial.finishIntroduction();
    await Future<void>.delayed(Duration.zero);
    final reopened = EchoExperience(store);
    await reopened.load();
    expect(reopened.theme, ThemeMode.dark);
    expect(reopened.dataSaver, isTrue);
    expect(reopened.introduced, isTrue);
    initial.dispose();
    reopened.dispose();
  });

  testWidgets('long lists construct only rows near the viewport',
      (tester) async {
    final api = SankofaApi(
        baseUrl: 'https://echo.test/api/v1/',
        client: MockClient((_) async {
          return http.Response.bytes(
              utf8.encode(jsonEncode({
                'results': List.generate(100, (index) => {'id': '$index'}),
              })),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }));
    var built = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Frame(
          title: 'List test',
          child: PageList(
            api: api,
            path: 'test/',
            tile: (row, _) {
              built++;
              return SizedBox(height: 72, child: Text('Row ${row['id']}'));
            },
          )),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Row 0'), findsOneWidget);
    expect(built, inInclusiveRange(1, 24));
    // The baseline built all 100 row widgets before passing them to ListView.
    debugPrint(
        'Echo list performance fixture: $built of 100 initial rows built.');
    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
  });
}
