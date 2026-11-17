import 'dart:async';
import 'package:flutter/material.dart';
import '../api.dart';
import '../ui.dart';
import 'chat.dart';
import 'market.dart';
import '../push.dart';

class InboxBell extends StatefulWidget {
  const InboxBell({super.key, required this.api});
  final SankofaApi api;
  @override
  State<InboxBell> createState() => _InboxBellState();
}

class _InboxBellState extends State<InboxBell> with WidgetsBindingObserver {
  Timer? timer;
  final inbox = GlobalKey<_InboxState>();
  int count = 0;
  String? latest;
  bool busy = false;
  bool active = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    timer = Timer.periodic(const Duration(seconds: 10), (_) => sync());
    sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    active = state == AppLifecycleState.resumed;
    if (active) sync();
  }

  Future<void> sync() async {
    if (busy || !active || !widget.api.signedIn) return;
    busy = true;
    try {
      final data = obj(await widget.api.request('notifications/unread/'));
      if (!mounted) return;
      final next = data['count'] as int;
      if (count != next || latest != data['latest']) {
        setState(() { count = next; latest = data['latest']; });
        await inbox.currentState?.refresh();
      }
    } catch (_) {
      // The next foreground refresh retries after connectivity returns.
    } finally { busy = false; }
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => IconButton(
    tooltip: 'Notifications',
    onPressed: () async { await go(c, NotificationsPage(key: inbox, api: widget.api)); if (mounted) await sync(); },
    icon: Badge(label: Text(count > 99 ? '99+' : '$count'), isLabelVisible: count > 0,
      child: const Icon(Icons.notifications_outlined)));
}

class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<NotificationsPage> createState() => _InboxState();
}

class _InboxState extends State<NotificationsPage> {
  final list = GlobalKey<PageListState>();
  SankofaApi get api => widget.api;
  Future<void> refresh() async { await list.currentState?.reload(); }
  @override
  Widget build(BuildContext c) => Frame(
      title: 'Notifications',
      child: PageList(
          api: api,
          key: list,
          path: 'notifications/',
          empty: 'You’re all caught up',
          hint: 'Your in-app updates appear here.',
          tile: (n, reload) => Card(
              child: ListTile(
                  leading: Icon(
                      n['read_at'] == null
                          ? Icons.notifications_active_outlined
                          : Icons.notifications_none,
                      color: AppColors.secondary),
                  onTap: () => attempt(c, () async {
                    if (n['read_at'] == null) {
                      await api.request('notifications/${n['id']}/read/', method: 'POST');
                      reload();
                    }
                    if (!c.mounted) return;
                    if (n['kind'] == 'reminder') await go(c, RemindersPage(api: api));
                    if (n['kind'] == 'order' || n['kind'] == 'rating') await go(c, OrdersPage(api: api));
                    if (n['kind'] == 'marketplace_appeal') await go(c, MarketplaceAppealsPage(api: api));
                    if (n['kind'] == 'chat') await go(c, ChatsPage(api: api));
                  }),
                  title: Text('${n['text']}'),
                  subtitle: Text(dateLabel(n['created_at'])),
                  trailing: n['read_at'] == null
                      ? TextButton(
                          onPressed: () => attempt(c, () async {
                                await api.request(
                                    'notifications/${n['id']}/read/',
                                    method: 'POST');
                                reload();
                              }),
                          child: const Text('Read'))
                      : null))));
}

class RemindersPage extends StatefulWidget {
  const RemindersPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<RemindersPage> createState() => _RemindersState();
}

class _RemindersState extends State<RemindersPage> {
  final list = GlobalKey<PageListState>();
  Future<void> form([Json? r]) async {
    if (await go<bool>(context, ReminderEditor(api: widget.api, reminder: r)) ==
        true) list.currentState?.reload();
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Afri Remind',
      fab: FloatingActionButton.extended(
          onPressed: () => form(),
          icon: const Icon(Icons.add_alarm),
          label: const Text('Set reminder')),
      child: PageList(
          key: list,
          api: widget.api,
          path: 'reminders/',
          header: Column(children: [
            TextButton.icon(icon: const Icon(Icons.group_outlined), label: const Text('Shared reminders and invitations'), onPressed: () => go(c, SharedRemindersPage(api: widget.api))),
            const Note('Times use your device’s local timezone. Reminders appear in your inbox when the server delivery job runs. Phone alerts require your permission and a configured notification service.'),
            TextButton.icon(icon: const Icon(Icons.notifications_active_outlined), label: const Text('Enable phone alerts'),
              onPressed: () => attempt(c, () => ReminderPush.enable(c, widget.api))),
            TextButton(onPressed: () => attempt(c, () async { await ReminderPush.disable(widget.api); if(c.mounted) notice(c, 'Phone alerts disabled for this session'); }), child: const Text('Disable phone alerts')),
          ]),
          empty: 'Make time for what matters',
          hint:
              'Plan an activity, a call, or something you don’t want to forget.',
          tile: (r, reload) => Card(
              child: ListTile(
                  leading: const Icon(Icons.alarm, color: AppColors.secondary),
                  title: Text('${r['title']}'),
                  subtitle: Text(
                      '${dateLabel(r['due_at'])}${r['completed_at'] != null ? ' · Completed' : r['delivered_at'] != null ? ' · Delivered' : ''}'),
                  onTap: () => form(r),
                  trailing: IconButton(
                      tooltip: 'Delete reminder',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        if (await confirm(c, 'Delete reminder?',
                                'This reminder will be removed.') &&
                            c.mounted)
                          await attempt(c, () async {
                            await widget.api.request('reminders/${r['id']}/',
                                method: 'DELETE');
                            reload();
                          });
                      })))));
}

class ReminderEditor extends StatefulWidget {
  const ReminderEditor({super.key, required this.api, this.reminder, this.targetType, this.targetId});
  final SankofaApi api;
  final Json? reminder;
  final String? targetType, targetId;
  @override
  State<ReminderEditor> createState() => _ReminderEditorState();
}

class _ReminderEditorState extends State<ReminderEditor> {
  late final title =
      TextEditingController(text: widget.reminder?['title'] ?? (widget.targetType != null ? 'Follow up' : ''));
  late DateTime due =
      DateTime.tryParse('${widget.reminder?['due_at']}')?.toLocal() ??
          DateTime.now().add(const Duration(hours: 1));
  bool busy = false, shared = false;
  String? error;
  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  Future<void> pick() async {
    final now = DateTime.now();
    final day = await showDatePicker(
        context: context,
        initialDate: due.isBefore(now) ? now : due,
        firstDate: now,
        lastDate: now.add(const Duration(days: 3650)));
    if (day == null || !mounted) return;
    final time = await showTimePicker(
        context: context, initialTime: TimeOfDay.fromDateTime(due));
    if (time != null && mounted)
      setState(() =>
          due = DateTime(day.year, day.month, day.day, time.hour, time.minute));
  }

  Future<void> save() async {
    if (title.text.trim().isEmpty || !due.isAfter(DateTime.now())) {
      setState(() => error = 'Add a title and choose a future time.');
      return;
    }
    setState(() => busy = true);
    try {
      await widget.api.request(
          shared ? 'shared-reminders/' : 'reminders/${widget.reminder == null ? '' : '${widget.reminder!['id']}/'}',
          method: widget.reminder == null ? 'POST' : 'PATCH',
          data: {
            'title': title.text.trim(),
            'due_at': due.toUtc().toIso8601String(),
            if (widget.reminder == null && widget.targetType != null)
              'target_type': widget.targetType,
            if (widget.reminder == null && widget.targetId != null)
              'target_id': widget.targetId
          });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Your reminder',
      child: ListView(padding: const EdgeInsets.all(24), children: [
        const Note('Message text is not copied. Shared reminders invite the conversation’s current members; each person chooses whether to accept.'),
        if (widget.reminder == null && ['chat', 'group'].contains(widget.targetType))
          SwitchListTile(title: const Text('Invite everyone in this conversation'), value: shared,
            onChanged: busy ? null : (v) => setState(() => shared = v)),
        if (widget.reminder?['target_type'] != null && widget.reminder?['target_type'] != '')
          TextButton.icon(
            icon: const Icon(Icons.open_in_new),
            label: Text(widget.reminder?['target'] == null ? 'Original item unavailable' : 'Open linked conversation or item'),
            onPressed: widget.reminder?['target'] == null ? null : () {
              final t = obj(widget.reminder!['target']);
              go(c, t['type'] == 'listing'
                ? ListingPage(api: widget.api, id: t['id'])
                : ChatPage(api: widget.api, id: t['id'], title: t['title'], group: t['type'] == 'group'));
            }),
        Wrap(spacing: 8, children: [
          for (final hours in [1, 24, 168])
            ActionChip(label: Text(hours == 1 ? 'In one hour' : hours == 24 ? 'Tomorrow' : 'Next week'),
              onPressed: busy ? null : () => setState(() => due = DateTime.now().add(Duration(hours: hours))))
        ]),
        TextField(
            controller: title,
            enabled: !busy,
            maxLength: 200,
            decoration: const InputDecoration(
                labelText: 'What would you like to remember?')),
        ListTile(
            leading: const Icon(Icons.calendar_month),
            title: Text(dateLabel(due.toIso8601String())),
            subtitle: Text('Local time · ${due.timeZoneName}'),
            onTap: busy ? null : pick),
        if (widget.reminder != null && widget.reminder!['completed_at'] == null)
          TextButton(onPressed: busy ? null : () => attempt(c, () async {
            setState(() => busy = true);
            try {
              await widget.api.request('reminders/${widget.reminder!['id']}/complete/', method: 'POST');
              if (c.mounted) Navigator.pop(c, true);
            } finally { if (mounted) setState(() => busy = false); }
          }), child: const Text('Mark completed')),
        if (error != null) Note(error!),
        FilledButton(
            onPressed: busy ? null : save,
            child: Text(busy ? 'Saving…' : 'Save reminder'))
      ]));
}

Future<void> remindAbout(BuildContext c, SankofaApi api, String type, String id) async {
  if (await go<bool>(c, ReminderEditor(api: api, targetType: type, targetId: id)) == true && c.mounted) {
    notice(c, 'Private reminder saved');
  }
}


class SharedRemindersPage extends StatelessWidget {
  const SharedRemindersPage({super.key, required this.api});
  final SankofaApi api;
  @override
  Widget build(BuildContext c) => Frame(title: 'Shared reminders', child: PageList(
    api: api, path: 'shared-reminders/', empty: 'No shared reminders', hint: 'Create one from a chat’s reminder button.',
    tile: (r, reload) => Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${r['title']}', style: Theme.of(c).textTheme.titleMedium),
      Text('${dateLabel(r['due_at'])} · ${r['cancelled'] == true ? 'Cancelled' : r['my_status']}'),
      if (r['cancelled'] != true && r['my_status'] == 'pending')
        Wrap(children: [for (final accept in [true, false]) TextButton(
          onPressed: () => attempt(c, () async { await api.request('shared-reminders/${r['id']}/respond/', method: 'POST', data: {'accept': accept}); reload(); }),
          child: Text(accept ? 'Accept reminder' : 'Decline'))]),
      if (r['cancelled'] != true && r['owner'] == api.userId)
        TextButton(onPressed: () => attempt(c, () async {
          if (await confirm(c, 'Cancel for everyone?', 'Accepted reminders will also be removed.')) {
            await api.request('shared-reminders/${r['id']}/', method: 'DELETE'); reload();
          }
        }), child: const Text('Cancel for everyone')),
    ])))));
}
