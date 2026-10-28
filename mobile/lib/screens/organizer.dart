import 'package:flutter/material.dart';
import '../api.dart';
import '../ui.dart';

class NotificationsPage extends StatelessWidget {
  const NotificationsPage({super.key, required this.api});
  final SankofaApi api;
  @override
  Widget build(BuildContext c) => Frame(
      title: 'Notifications',
      child: PageList(
          api: api,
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
          header: const Note(
              'Times use your device’s local timezone. Reminders appear in your in-app inbox when the server delivery job runs. Device push notifications are not enabled yet.'),
          empty: 'Make time for what matters',
          hint:
              'Plan an activity, a call, or something you don’t want to forget.',
          tile: (r, reload) => Card(
              child: ListTile(
                  leading: const Icon(Icons.alarm, color: AppColors.secondary),
                  title: Text('${r['title']}'),
                  subtitle: Text(
                      '${dateLabel(r['due_at'])}${r['delivered_at'] != null ? ' · Delivered' : ''}'),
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
  const ReminderEditor({super.key, required this.api, this.reminder});
  final SankofaApi api;
  final Json? reminder;
  @override
  State<ReminderEditor> createState() => _ReminderEditorState();
}

class _ReminderEditorState extends State<ReminderEditor> {
  late final title =
      TextEditingController(text: widget.reminder?['title'] ?? '');
  late DateTime due =
      DateTime.tryParse('${widget.reminder?['due_at']}')?.toLocal() ??
          DateTime.now().add(const Duration(hours: 1));
  bool busy = false;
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
          'reminders/${widget.reminder == null ? '' : '${widget.reminder!['id']}/'}',
          method: widget.reminder == null ? 'POST' : 'PATCH',
          data: {
            'title': title.text.trim(),
            'due_at': due.toUtc().toIso8601String()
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
        if (error != null) Note(error!),
        FilledButton(
            onPressed: busy ? null : save,
            child: Text(busy ? 'Saving…' : 'Save reminder'))
      ]));
}
