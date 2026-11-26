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
  testWidgets('render Echo against the same disposable Django fixtures',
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
      final font = File(
          '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf');
      await (FontLoader('Roboto')
            ..addFont(
                font.readAsBytes().then((bytes) => bytes.buffer.asByteData())))
          .load();
      await (FontLoader('MaterialIcons')
            ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
          .load();
    });

    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
    }

    Future<void> capture(String filename) async {
      await settle();
      final boundary = captureKey.currentContext!.findRenderObject()
          as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final snapshot = await boundary.toImage();
        try {
          final bytes =
              await snapshot.toByteData(format: ui.ImageByteFormat.png);
          final directory = Platform.environment['ECHO_SCREENSHOT_DIRECTORY']!;
          await Directory(directory).create(recursive: true);
          await File('$directory/$filename.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
        } finally {
          snapshot.dispose();
        }
      });
    }

    await tester.pumpWidget(
        RepaintBoundary(key: captureKey, child: SankofaApp(api: api)));
    await capture('sign-in');
    await tester.enterText(
        find.byType(TextField).at(0), 'preview1@example.test');
    await tester.enterText(find.byType(TextField).at(1), 'Preview-Only-2026!');
    await tester.tap(find.text('Sign in'));
    await settle();
    expect(api.signedIn, isTrue);
    await capture('chats');
    await tester.tap(find.text('Aminata · Demo').first);
    await capture('conversation');
    await tester.pageBack();
    await settle();
    await tester.tap(find.byType(NavigationDestination).at(1));
    await capture('community');
    final firstEcho = tester.getRect(find.byType(PostCard).first);
    debugPrint('390 px first Echo top: ${firstEcho.top.toStringAsFixed(1)}; '
        'height: ${firstEcho.height.toStringAsFixed(1)}');
    tester.view.physicalSize = const Size(320, 844);
    await capture('community-320');
    tester.view.physicalSize = const Size(390, 844);
    await settle();
    await tester.tap(find.byType(NavigationDestination).at(3));
    await capture('groups');
    await tester.tap(find.byType(NavigationDestination).at(4));
    await capture('you');
    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
    // The native WebSocket closes its handshake within five seconds.
    await tester.pump(const Duration(seconds: 5));
  });
}
