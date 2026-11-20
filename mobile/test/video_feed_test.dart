import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/community/video_feed.dart';

void main() {
  testWidgets('swipe up and down to navigate videos in feed order', (tester) async {
    final api = SankofaApi(
      baseUrl: 'https://sankofa.test/api/v1/',
      client: MockClient((_) async => http.Response('', 403)),
    );
    Json video(String id, String title) => {
          'id': id,
          'body': title,
          'media': [
            {'kind': 'video', 'path': 'media/$id/'},
          ],
        };

    await tester.pumpWidget(MaterialApp(
      home: VideoFeedPage(
        api: api,
        posts: [
          video('first', 'First clip'),
          {'id': 'photo', 'body': 'Photo post'},
          video('second', 'Second clip'),
        ],
        startId: 'first',
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('First clip'), findsOneWidget);

    await tester.fling(find.byType(PageView), const Offset(0, -320), 1200);
    await tester.pumpAndSettle();
    expect(find.text('Second clip'), findsOneWidget);
    expect(find.text('Photo post'), findsNothing);

    await tester.fling(find.byType(PageView), const Offset(0, 320), 1200);
    await tester.pumpAndSettle();
    expect(find.text('First clip'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    api.dispose();
  });
}
