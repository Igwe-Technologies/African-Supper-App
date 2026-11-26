import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('capture real Flutter screens connected to local Django',
      (tester) async {
    tester.view.physicalSize = const Size(430, 932);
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
          client: IOClient(HttpClient()));
      final font = File(
          '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf');
      final loader = FontLoader('Roboto')
        ..addFont(font.readAsBytes().then((b) => b.buffer.asByteData()));
      await loader.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    });
    final frames = <String>[];
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
    }

    Future<void> capture(String name) async {
      await settle();
      final boundary = captureKey.currentContext!.findRenderObject()
          as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1.5);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final dir = Directory('screenshots');
        await dir.create(recursive: true);
        await File('screenshots/$name.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
      frames.add(name);
    }

    await tester.pumpWidget(RepaintBoundary(
        key: captureKey,
        child: Directionality(
            textDirection: TextDirection.ltr,
            child: Column(children: [
              Container(
                  height: 28,
                  color: const Color(0xff142e59),
                  alignment: Alignment.center,
                  child: const Text('SAMPLE DATA · ACTUAL FLUTTER + DJANGO',
                      style: TextStyle(
                          fontFamily: 'Roboto',
                          fontSize: 10,
                          color: Colors.white,
                          decoration: TextDecoration.none))),
              Expanded(child: SankofaApp(api: api)),
            ]))));
    await capture('01-sign-in');
    await tester.enterText(
        find.byType(TextField).at(0), 'preview1@example.test');
    await tester.enterText(find.byType(TextField).at(1), 'Preview-Only-2026!');
    await tester.tap(find.text('Sign in'));
    await settle();
    for (var i = 0;
        i < 5 && find.byType(NavigationBar).evaluate().isEmpty;
        i++) {
      await settle();
    }
    expect(api.signedIn, true);
    await capture('02-chats');
    expect(find.text('Aminata · Demo'), findsOneWidget);
    await tester.tap(find.text('Aminata · Demo'));
    await settle();
    await tester.enterText(
        find.byType(TextField).last, 'Looking forward to meeting everyone!');
    await tester.tap(find.byTooltip('Send message'));
    await settle();
    expect(find.text('Looking forward to meeting everyone!'), findsOneWidget);
    await capture('03-conversation');
    await tester.tap(find.byType(BackButton).first);
    await settle();
    await tester.tap(find.byType(NavigationDestination).at(1));
    await settle();
    expect(find.textContaining('Small businesses, big ideas.'), findsOneWidget);
    await capture('04-community');
    await tester.tap(find.byTooltip('Create an Echo or status'));
    await settle();
    await tester.tap(find.text('Create an Echo'));
    await settle();
    await tester.enterText(
        find.byType(TextField).first, 'Planning our next community activity.');
    await capture('05-post-composer');
    final publish = find.widgetWithText(FilledButton, 'Echo');
    await tester.scrollUntilVisible(publish, 160,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(publish);
    await settle();
    await tester.runAsync(() async {
      final posts = rows(await api.request('social/posts/'));
      expect(
          posts.any((p) =>
              p['body'] == 'Planning our next community activity.' &&
              p['audience'] == 'private'),
          true);
    });
    await tester.tap(find.byType(NavigationDestination).at(2));
    await settle();
    expect(find.text('Handwoven market basket'), findsOneWidget);
    await capture('06-marketplace');
    await tester.tap(find.text('Handwoven market basket'));
    await settle();
    await capture('07-listing');
    await tester.tap(find.text('Request order'));
    await settle();
    await tester.tap(find.text('Place order request'));
    await settle();
    await tester.runAsync(() async {
      final orders = rows(await api.request('orders/'));
      expect(orders.length, 1);
      expect(orders.single['status'], 'pending');
    });
    await tester.tap(find.byType(BackButton).first);
    await settle();
    await tester.tap(find.byType(NavigationDestination).at(3));
    await settle();
    await capture('08-groups');
    await tester.tap(find.byTooltip('Reminders'));
    await settle();
    await capture('09-reminders');
    await tester.tap(find.byType(BackButton).first);
    await settle();
    await tester.tap(find.byType(NavigationDestination).at(4));
    await settle();
    await capture('10-account');
    await tester.tap(find.text('Privacy'));
    await settle();
    await capture('11-privacy');
    final phoneDiscovery =
        find.widgetWithText(SwitchListTile, 'Find me by phone number');
    await tester.scrollUntilVisible(phoneDiscovery, 120,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(phoneDiscovery);
    await settle();
    await tester.runAsync(() async {
      final privacy = obj(await api.request('profiles/me/privacy/'));
      expect(privacy['discoverable_by_phone'], true);
    });
    // Proof uses the same APIs as the screens, not a mock transport.
    debugPrint(
        'Integration verified against Django: sign-in, message, private Echo, order and privacy setting.');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await api.logout();
      api.dispose();
    });
    expect(frames.length, 11);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
