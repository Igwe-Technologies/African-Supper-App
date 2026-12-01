import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/main.dart';
import 'package:sankofa_connect/screens/community.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('render Echo branding and written sharing with a disposable Django backend',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const links = MethodChannel('com.llfbandit.app_links/events');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(links, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(links, null));

    final captureKey = GlobalKey();
    late SankofaApi api;
    await tester.runAsync(() async {
      HttpOverrides.global = null;
      api = SankofaApi(
        baseUrl: 'http://localhost:8000/api/v1/',
        client: IOClient(HttpClient()),
      );
      final font = File('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf');
      await (FontLoader('Roboto')..addFont(font.readAsBytes().then((bytes) => bytes.buffer.asByteData()))).load();
      await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    });

    Future<void> settle() async {
      for (var i = 0; i < 22; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
    }

    Future<void> capture(String name) async {
      await settle();
      final boundary = captureKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final rendered = await boundary.toImage(pixelRatio: 1.25);
        try {
          final bytes = await rendered.toByteData(format: ui.ImageByteFormat.png);
          await Directory('screenshots').create(recursive: true);
          await File('screenshots/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
        } finally {
          rendered.dispose();
        }
      });
    }

    await tester.pumpWidget(RepaintBoundary(key: captureKey, child: SankofaApp(api: api)));
    await capture('01-echo-sign-in');
    await tester.enterText(find.byType(TextField).at(0), 'preview1@example.test');
    await tester.enterText(find.byType(TextField).at(1), 'Preview-Only-2026!');
    await tester.tap(find.text('Sign in'));
    await settle();
    expect(api.signedIn, isTrue);
    await tester.tap(find.byType(NavigationDestination).at(1));
    await settle();

    final post = find.ancestor(
      of: find.text('A place to connect, share and grow together. Welcome to our community!'),
      matching: find.byType(PostCard),
    );
    expect(post, findsOneWidget);
    final share = find.descendant(of: post, matching: find.text('Share'));
    await tester.ensureVisible(share);
    await tester.tap(share);
    await settle();
    expect(find.text('Share written text'), findsOneWidget);
    await capture('02-echo-share');
    await tester.tap(find.text('Share as Echo Card'));
    await settle();
    expect(find.text('Share card'), findsOneWidget);
    await capture('03-echo-card');

    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
    // Let the test clock complete the WebSocket close handshake timeout.
    await tester.pump(const Duration(seconds: 5));
  });
}
