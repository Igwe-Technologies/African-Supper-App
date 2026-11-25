import 'dart:async';
import 'package:flutter/material.dart';
import 'package:app_links/app_links.dart';
import 'api.dart';
import 'session_store.dart';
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

class _AppState extends State<SankofaApp> with WidgetsBindingObserver {
  Timer? presenceTimer, reconnectTimer;
  bool get reconnecting => api.canOpenOffline && !api.signedIn;
  bool foreground = true;
  Future<void> presence() async {
    if (!api.signedIn) return;
    try { await api.request("profiles/me/presence/", method: foreground ? "POST" : "DELETE"); } catch (_) {}
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground && (restoreError != null || reconnecting) && !restoring) {
      unawaited(restore());
    }
    unawaited(presence());
  }
  late final api = widget.api ?? SankofaApi(sessionStore: SecureSessionStore(), enableOffline: true);
  bool restoring = true, slowStart = false;
  String? restoreError;
  Timer? startupHint;

  Future<void> restore() async {
    reconnectTimer?.cancel();
    setState(() { restoring = true; slowStart = false; restoreError = null; });
    startupHint?.cancel();
    startupHint = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => slowStart = true);
    });
    try {
      await api.restoreSession();
    } catch (_) {
      restoreError = api.hasPendingSession
          ? '${EchoBrand.name} couldn’t reconnect yet. Your sign-in is saved. Try again when the connection improves.'
          : '${EchoBrand.name} couldn’t finish opening. Try again in a moment.';
    } finally {
      startupHint?.cancel();
      if (mounted) {
        setState(() => restoring = false);
        openPendingLink();
        if (reconnecting) {
          reconnectTimer = Timer(const Duration(seconds: 12), () {
            if (mounted && foreground && reconnecting) unawaited(restore());
          });
        }
      }
    }
  }
  final nav = GlobalKey<NavigatorState>();
  bool wasSignedIn = false, hadHome = false;
  StreamSubscription<Uri>? links;
  Uri? pendingLink;

  void receiveLink(Uri uri) {
    try {
      if (groupInviteToken(uri, api) == null && sharedPostId(uri, api) == null) return;
      pendingLink = uri;
      openPendingLink();
    } catch (_) {
      // Ignore malformed links.
    }
  }

  void openPendingLink() {
    if (!mounted || restoring || restoreError != null || !api.signedIn ||
        api.profileSetupPending || pendingLink == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final uri = pendingLink;
      final navigator = nav.currentState;
      if (!mounted || !api.signedIn || uri == null || navigator == null) return;
      pendingLink = null;
      final token = groupInviteToken(uri, api);
      final id = sharedPostId(uri, api);
      if (token != null) {
        navigator.push(MaterialPageRoute<void>(builder: (_) => JoinGroupPage(api: api, token: token)));
      } else if (id != null) {
        navigator.push(MaterialPageRoute<void>(builder: (_) => PostDetailPage(api: api, id: id)));
      }
    });
  }

  @override
  void initState() {
    super.initState();
    api.addListener(changed);
    unawaited(restore());
    try {
      links = AppLinks().uriLinkStream.listen(receiveLink, onError: (Object _) {});
    } catch (_) {
      // Deep linking is optional on platforms without a handler.
    }
    WidgetsBinding.instance.addObserver(this);
    presenceTimer = Timer.periodic(const Duration(seconds: 45), (_) { if (foreground) unawaited(presence()); });
  }

  void changed() {
    if (api.signedIn && !wasSignedIn) unawaited(presence());
    final hasHome = api.signedIn || api.canOpenOffline;
    if (!hasHome && hadHome) {
      nav.currentState?.popUntil((r) => r.isFirst);
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    }
    wasSignedIn = api.signedIn;
    hadHome = hasHome;
    openPendingLink();
    setState(() {});
  }

  @override
  void dispose() {
    presenceTimer?.cancel();
    startupHint?.cancel();
    reconnectTimer?.cancel();
    links?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    api.removeListener(changed);
    if (widget.api == null) api.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => MaterialApp(
      navigatorKey: nav,
      title: EchoBrand.name,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: api.canOpenOffline && !api.profileSetupPending
          ? HomePage(key: ValueKey(api.userId), api: api, reconnect: restore)
          : restoring || restoreError != null
          ? Scaffold(body: Center(child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const EchoLogo(size: 80),
                const SizedBox(height: 12),
                const Text(EchoBrand.tagline, textAlign: TextAlign.center),
                const SizedBox(height: 24),
                if (restoring) ...[
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text(slowStart ? 'Reconnecting to ${EchoBrand.name}…' : 'Opening ${EchoBrand.name}…',
                      textAlign: TextAlign.center),
                ] else ...[
                  Text(restoreError!, textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: restore, child: const Text('Try again')),
                ],
              ]))))
          : api.signedIn
              ? (api.profileSetupPending ? ProfileSetupPage(api: api) : HomePage(key: ValueKey(api.userId), api: api, reconnect: restore))
              : LoginPage(api: api));
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.api, this.reconnect});
  final SankofaApi api;
  final VoidCallback? reconnect;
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
                  const EchoLogo(size: 44),
                  const SizedBox(width: 10),
                  Text(names[tab])
                ]),
                actions: [
                  IconButton(
                      tooltip: 'Reminders',
                      onPressed: () => go(c, RemindersPage(api: widget.api)),
                      icon: const Icon(Icons.alarm_outlined)),
                  InboxBell(key: ValueKey(widget.api.userId), api: widget.api)
                ]),
            body: Column(children: [
              if (!widget.api.signedIn && widget.api.canOpenOffline)
                MaterialBanner(
                  content: const Text('Reconnecting. Saved chats and downloads are available.'),
                  actions: [TextButton(onPressed: widget.reconnect, child: const Text('Retry'))]),
              Expanded(child: Row(children: [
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
            ]))]),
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
