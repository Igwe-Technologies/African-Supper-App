import 'dart:async';
import 'package:flutter/material.dart';
import 'api.dart';

void main() => runApp(const SankofaApp());
class SankofaApp extends StatelessWidget {
  const SankofaApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Sankofa Connect', debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff123b77)), scaffoldBackgroundColor: const Color(0xfff6f8fc), inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder())),
    home: LoginPage(api: SankofaApi()),
  );
}
void notice(BuildContext context, Object error) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));

class LoginPage extends StatefulWidget {
  final SankofaApi api;
  const LoginPage({super.key, required this.api});
  @override
  State<LoginPage> createState() => _LoginPageState();
}
class _LoginPageState extends State<LoginPage> {
  final phone = TextEditingController();
  final password = TextEditingController();
  final code = TextEditingController();
  bool register = false, sent = false, busy = false;
  @override
  void dispose() { phone.dispose(); password.dispose(); code.dispose(); super.dispose(); }
  Future<void> submit() async {
    setState(() => busy = true);
    try {
      if (register && !sent) {
        await widget.api.request('auth/register/', method: 'POST', data: {'phone_number': phone.text.trim()});
        if (mounted) setState(() => sent = true);
        return;
      }
      if (register) { await widget.api.register(phone.text.trim(), code.text.trim(), password.text); }
      else { await widget.api.login(phone.text.trim(), password.text); }
      password.clear(); code.clear();
      if (mounted) Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => HomePage(api: widget.api)));
    } catch (e) { if (mounted) notice(context, e); }
    finally { if (mounted) setState(() => busy = false); }
  }
  @override
  Widget build(BuildContext context) => Scaffold(body: SafeArea(child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    const Icon(Icons.public, size: 64, color: Color(0xff123b77)), const SizedBox(height: 20),
    Text('Sankofa Connect', style: Theme.of(context).textTheme.headlineMedium, textAlign: TextAlign.center),
    const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Text('Connect with your people. Choose what you share.', textAlign: TextAlign.center)),
    TextField(controller: phone, keyboardType: TextInputType.phone, enabled: !busy && !sent, decoration: const InputDecoration(labelText: 'Phone number', hintText: '+232…')),
    const SizedBox(height: 16),
    if (!register || sent) TextField(controller: password, obscureText: true, enableSuggestions: false, autocorrect: false, decoration: InputDecoration(labelText: register ? 'Create password (10+ characters)' : 'Password')),
    if (sent) Padding(padding: const EdgeInsets.only(top: 16), child: TextField(controller: code, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Verification code'))),
    const SizedBox(height: 24), FilledButton(onPressed: busy ? null : submit, child: Text(busy ? 'Please wait…' : register ? (sent ? 'Create account' : 'Send verification code') : 'Sign in')),
    TextButton(onPressed: busy ? null : () => setState(() { register = !register; sent = false; code.clear(); password.clear(); }), child: Text(register ? 'Already a member? Sign in' : 'Create an account')),
    const Text('Your sign-in stays on this device only while the app is open. Online status and phone discovery start hidden.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12)),
  ]))))));
}

class HomePage extends StatefulWidget {
  final SankofaApi api;
  const HomePage({super.key, required this.api});
  @override
  State<HomePage> createState() => _HomePageState();
}
class _HomePageState extends State<HomePage> {
  int tab = 0;
  int revision = 0;
  static const titles = ['Chats', 'Community', 'Marketplace', 'Groups', 'You'];
  static const paths = ['messaging/conversations/', 'social/posts/', 'marketplace/listings/', 'groups/'];
  Future<void> logout() async {
    try { await widget.api.logout(); } catch (e) { if (mounted) notice(context, 'Signed out on this device. Server logout could not be confirmed.'); }
    if (mounted) Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => LoginPage(api: widget.api)), (_) => false);
  }
  void open(String title, String path) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => Scaffold(appBar: AppBar(title: Text(title)), body: ResourceList(api: widget.api, path: path))));
  Future<void> compose() async {
    if (tab == 1) {
      final body = await prompt(context, 'Create a private post', 'What would you like to write?');
      if (body == null || body.trim().isEmpty) return;
      try { await widget.api.request('social/posts/', method: 'POST', data: {'body': body, 'audience': 'private'}); if (mounted) setState(() => revision++); }
      catch (e) { if (mounted) notice(context, e); }
    } else if (tab == 3) {
      final name = await prompt(context, 'Create group', 'Group name');
      if (name == null || name.trim().isEmpty) return;
      try { await widget.api.request('groups/', method: 'POST', data: {'name': name}); if (mounted) setState(() => revision++); }
      catch (e) { if (mounted) notice(context, e); }
    } else if (tab == 0) {
      final username = await prompt(context, 'Find a person', 'Username');
      if (username == null || username.trim().isEmpty) return;
      try {
        final person = await widget.api.request('profiles/username/${Uri.encodeComponent(username.trim())}/');
        final conversation = await widget.api.request('messaging/conversations/', method: 'POST', data: {'user_id': person['user_id']});
        if (mounted) Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatPage(api: widget.api, id: conversation['id'], group: false, title: username)));
      } catch (e) { if (mounted) notice(context, e); }
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(titles[tab]), actions: [IconButton(tooltip: 'Notifications', icon: const Icon(Icons.notifications_outlined), onPressed: () => open('Notifications', 'notifications/'))]),
    body: tab == 4 ? ListView(children: [
      const Padding(padding: EdgeInsets.all(24), child: Text('Your account. Your choices.', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold))),
      ListTile(leading: const Icon(Icons.lock_outline), title: const Text('Privacy settings'), onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PrivacyPage(api: widget.api)))),
      ListTile(leading: const Icon(Icons.contacts_outlined), title: const Text('Contacts'), onTap: () => open('Contacts', 'contacts/')),
      ListTile(leading: const Icon(Icons.group_add_outlined), title: const Text('Group invitations'), onTap: () => open('Invitations', 'groups/invitations/')),
      ListTile(leading: const Icon(Icons.receipt_long), title: const Text('Orders'), onTap: () => open('Orders', 'orders/')),
      ListTile(leading: const Icon(Icons.alarm), title: const Text('Reminders'), onTap: () => open('Reminders', 'reminders/')),
      ListTile(leading: const Icon(Icons.account_balance_wallet_outlined), title: const Text('Wallet'), subtitle: const Text('Transfers require verified, enabled wallets.'), onTap: () => open('Wallet', 'wallets/')),
      ListTile(leading: const Icon(Icons.devices), title: const Text('Signed-in devices'), onTap: () => open('Devices', 'auth/devices/')),
      ListTile(leading: const Icon(Icons.logout), title: const Text('Sign out'), onTap: logout),
    ]) : ResourceList(key: ValueKey('$tab-$revision'), api: widget.api, path: paths[tab], onTap: (item) {
      if (tab == 0 || tab == 3) Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatPage(api: widget.api, id: item['id'], group: tab == 3, title: item['name'] ?? item['other_participant']?['display_name'] ?? 'Conversation')));
    }),
    floatingActionButton: [0, 1, 3].contains(tab) ? FloatingActionButton(onPressed: compose, child: const Icon(Icons.add)) : null,
    bottomNavigationBar: NavigationBar(selectedIndex: tab, onDestinationSelected: (i) => setState(() => tab = i), destinations: const [NavigationDestination(icon: Icon(Icons.chat_bubble_outline), label: 'Chats'), NavigationDestination(icon: Icon(Icons.people_outline), label: 'Community'), NavigationDestination(icon: Icon(Icons.storefront), label: 'Market'), NavigationDestination(icon: Icon(Icons.groups_outlined), label: 'Groups'), NavigationDestination(icon: Icon(Icons.person_outline), label: 'You')]),
  );
}
Future<String?> prompt(BuildContext context, String title, String label) async {
  final controller = TextEditingController();
  final result = await showDialog<String>(context: context, builder: (context) => AlertDialog(title: Text(title), content: TextField(controller: controller, maxLength: 4000, minLines: 1, maxLines: 5, decoration: InputDecoration(labelText: label)), actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(context, controller.text), child: const Text('Continue'))]));
  controller.dispose(); return result;
}

class ResourceList extends StatefulWidget {
  final SankofaApi api;
  final String path;
  final void Function(Map<String, dynamic>)? onTap;
  const ResourceList({super.key, required this.api, required this.path, this.onTap});
  @override
  State<ResourceList> createState() => _ResourceListState();
}
class _ResourceListState extends State<ResourceList> {
  List<dynamic> items = [];
  String? error;
  bool loading = true;
  @override
  void initState() { super.initState(); reload(); }
  Future<void> reload() async {
    try {
      final data = await widget.api.request(widget.path);
      if (mounted) setState(() { items = data is List ? data : (data?['results'] ?? []); error = null; loading = false; });
    } catch (e) { if (mounted) setState(() { error = '$e'; loading = false; }); }
  }
  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    if (error != null) return Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [Text(error!, textAlign: TextAlign.center), TextButton(onPressed: reload, child: const Text('Try again'))])));
    return RefreshIndicator(onRefresh: reload, child: ListView(padding: const EdgeInsets.all(16), physics: const AlwaysScrollableScrollPhysics(), children: [
      if (items.isEmpty) const Padding(padding: EdgeInsets.all(40), child: Text('Nothing here yet.', textAlign: TextAlign.center)),
      for (final raw in items) Builder(builder: (context) {
        final item = Map<String, dynamic>.from(raw);
        final person = item['other_participant'];
        final title = item['title'] ?? item['name'] ?? item['display_name'] ?? item['username'] ?? item['device_name'] ?? item['body'] ?? item['text'] ?? (person is Map ? person['display_name'] ?? person['username'] : null) ?? (item.containsKey('balance') ? 'Balance: ${item['balance']}' : 'Item');
        final subtitle = item['description'] ?? item['audience'] ?? item['status'] ?? item['due_at'] ?? item['created_at'] ?? '';
        return Card(child: ListTile(title: Text('$title', maxLines: 4, overflow: TextOverflow.ellipsis), subtitle: Text('$subtitle', maxLines: 2, overflow: TextOverflow.ellipsis), onTap: widget.onTap == null ? null : () => widget.onTap!(item), trailing: widget.path == 'groups/invitations/' ? TextButton(child: const Text('Accept'), onPressed: () async {
          try { await widget.api.request('groups/${item['group_id']}/accept/', method: 'POST', data: {}); await reload(); } catch (e) { if (context.mounted) notice(context, e); }
        }) : null));
      }),
    ]));
  }
}

class ChatPage extends StatefulWidget {
  final SankofaApi api;
  final String id, title;
  final bool group;
  const ChatPage({super.key, required this.api, required this.id, required this.title, required this.group});
  @override
  State<ChatPage> createState() => _ChatPageState();
}
class _ChatPageState extends State<ChatPage> {
  final text = TextEditingController();
  final listKey = GlobalKey<_ResourceListState>();
  Timer? timer;
  bool sending = false;
  String get path => widget.group ? 'groups/${widget.id}/messages/' : 'messaging/conversations/${widget.id}/messages/';
  @override
  void initState() { super.initState(); timer = Timer.periodic(const Duration(seconds: 10), (_) => listKey.currentState?.reload()); }
  @override
  void dispose() { timer?.cancel(); text.dispose(); super.dispose(); }
  Future<void> send() async {
    if (sending || text.text.trim().isEmpty) return;
    setState(() => sending = true);
    try { await widget.api.request(path, method: 'POST', data: {'body': text.text.trim()}); text.clear(); await listKey.currentState?.reload(); }
    catch (e) { if (mounted) notice(context, e); }
    finally { if (mounted) setState(() => sending = false); }
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(widget.title)), body: Column(children: [Expanded(child: ResourceList(key: listKey, api: widget.api, path: path)), SafeArea(top: false, child: Padding(padding: const EdgeInsets.all(12), child: Row(children: [Expanded(child: TextField(controller: text, maxLength: 4000, decoration: const InputDecoration(labelText: 'Message', counterText: ''), onSubmitted: (_) => send())), IconButton(tooltip: 'Send', onPressed: sending ? null : send, icon: const Icon(Icons.send))])))]));
}

class PrivacyPage extends StatefulWidget {
  final SankofaApi api;
  const PrivacyPage({super.key, required this.api});
  @override
  State<PrivacyPage> createState() => _PrivacyPageState();
}
class _PrivacyPageState extends State<PrivacyPage> {
  Map<String, dynamic>? settings;
  String? error;
  bool saving = false;
  @override
  void initState() { super.initState(); load(); }
  Future<void> load() async {
    try { final data = await widget.api.request('profiles/me/privacy/'); if (mounted) setState(() { settings = Map<String, dynamic>.from(data); error = null; }); }
    catch (e) { if (mounted) setState(() => error = '$e'); }
  }
  Future<void> change(String key, dynamic value) async {
    setState(() => saving = true);
    try { await widget.api.request('profiles/me/privacy/', method: 'PATCH', data: {key: value}); await load(); }
    catch (e) { if (mounted) notice(context, e); }
    finally { if (mounted) setState(() => saving = false); }
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Privacy')), body: settings == null ? Center(child: error == null ? const CircularProgressIndicator() : TextButton(onPressed: load, child: Text(error!))) : ListView(padding: const EdgeInsets.all(20), children: [
    const Text('Choose who can see you and reach you. Changes apply immediately.'), const SizedBox(height: 20),
    for (final entry in {'profile_visibility': 'Profile details', 'status_visibility': 'Online status', 'message_permission': 'Messages', 'call_permission': 'Calls'}.entries) Padding(padding: const EdgeInsets.only(bottom: 20), child: DropdownButtonFormField<String>(value: settings![entry.key], decoration: InputDecoration(labelText: entry.value), items: const [DropdownMenuItem(value: 'nobody', child: Text('Nobody')), DropdownMenuItem(value: 'contacts', child: Text('My contacts')), DropdownMenuItem(value: 'everyone', child: Text('Everyone'))], onChanged: saving ? null : (v) { if (v != null) change(entry.key, v); })),
    SwitchListTile(title: const Text('Find me by phone number'), subtitle: const Text('Off by default. People must already have your number to match it.'), value: settings!['discoverable_by_phone'] == true, onChanged: saving ? null : (v) => change('discoverable_by_phone', v)),
  ]));
}
