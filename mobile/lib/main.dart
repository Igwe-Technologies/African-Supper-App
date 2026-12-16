import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:app_links/app_links.dart';
import 'api.dart';
import 'session_store.dart';
import 'experience.dart';
import 'screens/welcome.dart';
import 'ui.dart';
import 'screens/auth.dart';
import 'screens/chat.dart';
import 'screens/community.dart';
import 'screens/market.dart';
import 'screens/groups.dart';
import 'screens/account.dart';
import 'language.dart';
import 'screens/organizer.dart';

void main() => runApp(const SankofaApp());

class SankofaApp extends StatefulWidget {
  const SankofaApp({super.key, this.api, this.experience});
  final SankofaApi? api;
  final EchoExperience? experience;
  @override
  State<SankofaApp> createState() => _AppState();
}

class _AppState extends State<SankofaApp> with WidgetsBindingObserver {
  Timer? presenceTimer, reconnectTimer;
  bool get reconnecting => api.hasPendingSession;
  bool foreground = true, manualSignIn = false;
  int automaticRetries = 0;
  Future<void> presence() async {
    if (!api.signedIn) return;
    try {
      await api.request("profiles/me/presence/",
          method: foreground ? "POST" : "DELETE");
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground &&
        !manualSignIn &&
        (restoreError != null || reconnecting) &&
        !restoring) {
      unawaited(restore());
    } else if (foreground) {
      unawaited(api.recheckSavedMedia());
    }
    unawaited(presence());
  }

  late final api = widget.api ??
      SankofaApi(sessionStore: SecureSessionStore(), enableOffline: true);
  late final EchoExperience experience =
      widget.experience ?? EchoExperience(SecureSessionStore());
  bool restoring = true, slowStart = false;
  String? restoreError;
  Timer? startupHint;

  Future<void> retryManually() async {
    automaticRetries = 0;
    await restore();
  }

  Future<void> restore() async {
    reconnectTimer?.cancel();
    setState(() {
      restoring = true;
      slowStart = false;
      restoreError = null;
    });
    startupHint?.cancel();
    startupHint = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => slowStart = true);
    });
    try {
      await api.restoreSession();
      unawaited(api.recheckSavedMedia());
    } catch (_) {
      restoreError = api.hasPendingSession
          ? '${EchoBrand.name} couldn’t reconnect yet. Your sign-in is saved. Try again when the connection improves.'
          : '${EchoBrand.name} couldn’t finish opening. Try again in a moment.';
    } finally {
      startupHint?.cancel();
      if (mounted) {
        setState(() => restoring = false);
        openPendingLink();
        if (reconnecting && automaticRetries < 1) {
          automaticRetries++;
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
      if (groupInviteToken(uri, api) == null && sharedPostId(uri, api) == null)
        return;
      pendingLink = uri;
      openPendingLink();
    } catch (_) {
      // Ignore malformed links.
    }
  }

  void openPendingLink() {
    if (!mounted ||
        restoring ||
        restoreError != null ||
        !api.signedIn ||
        api.profileSetupPending ||
        pendingLink == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final uri = pendingLink;
      final navigator = nav.currentState;
      if (!mounted || !api.signedIn || uri == null || navigator == null) return;
      pendingLink = null;
      final token = groupInviteToken(uri, api);
      final id = sharedPostId(uri, api);
      if (token != null) {
        navigator.push(MaterialPageRoute<void>(
            builder: (_) => JoinGroupPage(api: api, token: token)));
      } else if (id != null) {
        navigator.push(MaterialPageRoute<void>(
            builder: (_) => PostDetailPage(api: api, id: id)));
      }
    });
  }

  @override
  void initState() {
    super.initState();
    api.addListener(changed);
    experience.addListener(appearanceChanged);
    if (widget.api == null || widget.experience != null)
      unawaited(experience.load());
    unawaited(restore());
    try {
      links =
          AppLinks().uriLinkStream.listen(receiveLink, onError: (Object _) {});
    } catch (_) {
      // Deep linking is optional on platforms without a handler.
    }
    WidgetsBinding.instance.addObserver(this);
    presenceTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (foreground) unawaited(presence());
    });
  }

  void appearanceChanged() {
    api.dataSaver = experience.dataSaver;
    api.autoplay = experience.autoplay;
    if (mounted) setState(() {});
  }

  void changed() {
    if (api.signedIn && !wasSignedIn) {
      manualSignIn = false;
      automaticRetries = 0;
      unawaited(presence());
    }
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
    experience.removeListener(appearanceChanged);
    if (widget.experience == null) experience.dispose();
    if (widget.api == null) api.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => MaterialApp(
      navigatorKey: nav,
      title: EchoBrand.name,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: experience.theme,
      locale: experience.locale,
      supportedLocales: const [Locale("en"), Locale("fr")],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return EchoExperienceScope(
          experience: experience,
          child: MediaQuery(
            data: media.copyWith(
              textScaler:
                  EchoTextScaler(media.textScaler, experience.displayScale),
            ),
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
      home: openingSurface());

  Widget openingSurface() {
    if ((api.signedIn || api.canOpenOffline) && !api.profileSetupPending) {
      return HomePage(
          key: ValueKey(api.userId),
          api: api,
          reconnect: retryManually,
          experience: experience);
    }
    if (manualSignIn && !api.signedIn) return LoginPage(api: api);
    if (restoring || restoreError != null) {
      return EchoStartup(
        connecting: restoring,
        message: restoreError ??
            (slowStart
                ? 'Waiting for Echo’s server…'
                : 'Opening ${EchoBrand.name}…'),
        retry: restoring ? null : retryManually,
        signIn: restoring
            ? null
            : () {
                reconnectTimer?.cancel();
                setState(() => manualSignIn = true);
              },
      );
    }
    if (api.signedIn) return ProfileSetupPage(api: api);
    if (!experience.introduced)
      return EchoIntroduction(finish: experience.finishIntroduction);
    return LoginPage(api: api);
  }
}

class HomePage extends StatefulWidget {
  const HomePage(
      {super.key, required this.api, this.reconnect, this.experience});
  final SankofaApi api;
  final VoidCallback? reconnect;
  final EchoExperience? experience;
  @override
  State<HomePage> createState() => _HomeState();
}

class _HomeState extends State<HomePage> {
  int tab = 0, unread = 0;
  final visited = <int>{0};
  void select(int index) => setState(() {
        tab = index;
        visited.add(index);
      });
  void updateUnread(int count) {
    if (mounted && count != unread) setState(() => unread = count);
  }

  Widget destination(IconData icon, int index) {
    final symbol = Icon(icon);
    if (index != 0 || unread == 0) return symbol;
    return Semantics(
      label: '$unread unread messages in loaded conversations',
      child: Badge(label: Text(unread > 99 ? '99+' : '$unread'), child: symbol),
    );
  }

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
      ChatsPage(api: widget.api, selected: tab == 0, onUnread: updateUnread),
      CommunityPage(api: widget.api, selected: tab == 1),
      MarketPage(api: widget.api),
      GroupsPage(api: widget.api),
      AccountPage(api: widget.api, experience: widget.experience)
    ];
    return LayoutBuilder(
        builder: (c, s) => PopScope(
            canPop: tab == 0,
            onPopInvokedWithResult: (didPop, result) {
              if (!didPop && tab != 0) select(0);
            },
            child: Scaffold(
                appBar: AppBar(
                    title: Row(children: [
                      const EchoLogo(size: 34),
                      const SizedBox(width: EchoSpace.sm),
                      Flexible(
                          child: Text(tr(c, names[tab]),
                              maxLines: 1, overflow: TextOverflow.ellipsis))
                    ]),
                    actions: [
                      IconButton(
                          tooltip: tr(c, 'Reminders'),
                          onPressed: () =>
                              go(c, RemindersPage(api: widget.api)),
                          icon: const Icon(Icons.alarm_outlined)),
                      InboxBell(
                          key: ValueKey(widget.api.userId), api: widget.api)
                    ]),
                body: Column(children: [
                  if (!widget.api.signedIn && widget.api.canOpenOffline)
                    MaterialBanner(
                        content: const Text(
                            'Reconnecting. Previously loaded chats and downloads are available.'),
                        actions: [
                          TextButton(
                              onPressed: widget.reconnect,
                              child: const Text('Retry'))
                        ]),
                  Expanded(
                      child: Row(children: [
                    if (s.maxWidth >= 800)
                      NavigationRail(
                          selectedIndex: tab,
                          labelType: NavigationRailLabelType.all,
                          onDestinationSelected: select,
                          destinations: [
                            for (var i = 0; i < 5; i++)
                              NavigationRailDestination(
                                  icon: destination(icons[i], i),
                                  label: Text(tr(c, names[i])))
                          ]),
                    Expanded(
                        child: Center(
                            child: ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 850),
                                child: IndexedStack(index: tab, children: [
                                  for (var i = 0; i < pages.length; i++)
                                    TickerMode(
                                      enabled: i == tab,
                                      child: visited.contains(i)
                                          ? pages[i]
                                          : const SizedBox.shrink(),
                                    ),
                                ]))))
                  ]))
                ]),
                bottomNavigationBar: s.maxWidth >= 800
                    ? null
                    : NavigationBar(
                        height: 64,
                        animationDuration:
                            EchoMotion.duration(c, EchoMotion.quick),
                        labelBehavior: MediaQuery.textScalerOf(c).scale(12) > 17
                            ? NavigationDestinationLabelBehavior
                                .onlyShowSelected
                            : NavigationDestinationLabelBehavior.alwaysShow,
                        selectedIndex: tab,
                        onDestinationSelected: select,
                        destinations: [
                            for (var i = 0; i < 5; i++)
                              NavigationDestination(
                                  icon: destination(icons[i], i),
                                  label: tr(c, names[i]))
                          ]))));
  }
}
