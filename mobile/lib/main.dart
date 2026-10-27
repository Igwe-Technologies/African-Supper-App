import 'package:flutter/material.dart';
import 'api.dart';
import 'ui.dart';
import 'screens/auth.dart';
import 'screens/chat.dart';
import 'screens/community.dart';
import 'screens/market.dart';
import 'screens/groups.dart';
import 'screens/account.dart';
import 'screens/organizer.dart';

void main() => runApp(const SankofaApp());

class SankofaApp extends StatefulWidget {
  const SankofaApp({super.key, this.api});
  final SankofaApi? api;
  @override
  State<SankofaApp> createState() => _AppState();
}

class _AppState extends State<SankofaApp> {
  late final api = widget.api ?? SankofaApi();
  final nav = GlobalKey<NavigatorState>();
  bool wasSignedIn = false;
  @override
  void initState() {
    super.initState();
    api.addListener(changed);
  }

  void changed() {
    if (!api.signedIn && wasSignedIn) {
      nav.currentState?.popUntil((r) => r.isFirst);
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    }
    wasSignedIn = api.signedIn;
    setState(() {});
  }

  @override
  void dispose() {
    api.removeListener(changed);
    if (widget.api == null) api.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => MaterialApp(
      navigatorKey: nav,
      title: 'Sankofa Connect',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
              seedColor: teal, primary: navy, secondary: teal),
          scaffoldBackgroundColor: const Color(0xfff7f8fc),
          appBarTheme: const AppBarTheme(
              backgroundColor: Color(0xfff7f8fc), foregroundColor: navy),
          cardTheme: CardTheme(
              elevation: 0,
              color: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18))),
          inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: Colors.white,
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(14)))),
      home: api.signedIn ? HomePage(api: api) : LoginPage(api: api));
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<HomePage> createState() => _HomeState();
}

class _HomeState extends State<HomePage> {
  int tab = 0;
  static const names = ['Chats', 'Community', 'Market', 'Groups', 'You'];
  static const icons = [
    Icons.chat_bubble_outline,
    Icons.diversity_2_outlined,
    Icons.storefront_outlined,
    Icons.groups_outlined,
    Icons.person_outline
  ];
  @override
  void initState() {
    super.initState();
    widget.api.allCountries().catchError((_) => <Json>[]);
  }

  @override
  Widget build(BuildContext c) {
    final pages = [
      ChatsPage(api: widget.api),
      CommunityPage(api: widget.api),
      MarketPage(api: widget.api),
      GroupsPage(api: widget.api),
      AccountPage(api: widget.api)
    ];
    return LayoutBuilder(
        builder: (c, s) => Scaffold(
            appBar: AppBar(
                title: Row(children: [
                  const Icon(Icons.diversity_2, color: teal),
                  const SizedBox(width: 10),
                  Text(names[tab])
                ]),
                actions: [
                  IconButton(
                      tooltip: 'Reminders',
                      onPressed: () => go(c, RemindersPage(api: widget.api)),
                      icon: const Icon(Icons.alarm_outlined)),
                  IconButton(
                      tooltip: 'Notifications',
                      onPressed: () =>
                          go(c, NotificationsPage(api: widget.api)),
                      icon: const Icon(Icons.notifications_outlined))
                ]),
            body: Row(children: [
              if (s.maxWidth >= 800)
                NavigationRail(
                    selectedIndex: tab,
                    labelType: NavigationRailLabelType.all,
                    onDestinationSelected: (i) => setState(() => tab = i),
                    destinations: [
                      for (var i = 0; i < 5; i++)
                        NavigationRailDestination(
                            icon: Icon(icons[i]), label: Text(names[i]))
                    ]),
              Expanded(
                  child: Center(
                      child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 850),
                          child: pages[tab])))
            ]),
            bottomNavigationBar: s.maxWidth >= 800
                ? null
                : NavigationBar(
                    selectedIndex: tab,
                    onDestinationSelected: (i) => setState(() => tab = i),
                    destinations: [
                        for (var i = 0; i < 5; i++)
                          NavigationDestination(
                              icon: Icon(icons[i]), label: names[i])
                      ])));
  }
}
