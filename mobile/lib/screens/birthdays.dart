import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../api.dart';
import '../language.dart';
import '../ui.dart';

class BirthdaySettings extends StatefulWidget {
  const BirthdaySettings({super.key, required this.api});
  final SankofaApi api;

  @override
  State<BirthdaySettings> createState() => _BirthdaySettingsState();
}

class _BirthdaySettingsState extends State<BirthdaySettings> {
  int? month, day;
  bool loading = true,
      saved = false,
      busy = false,
      remind = true,
      share = false;
  Object? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final data = obj(await widget.api.request('profiles/me/birthday/'));
      if (!mounted) return;
      setState(() {
        month = data['month'] as int?;
        day = data['day'] as int?;
        saved = month != null;
        remind = data['remind_me'] != false;
        share = data['share_in_groups'] == true;
      });
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> save({bool remove = false}) async {
    if (busy || (!remove && (month == null || day == null))) return;
    setState(() => busy = true);
    try {
      await widget.api.request('profiles/me/birthday/',
          method: remove ? 'DELETE' : 'PUT',
          data: remove
              ? null
              : {
                  'month': month,
                  'day': day,
                  'remind_me': remind,
                  'share_in_groups': share,
                });
      if (!mounted) return;
      setState(() {
        saved = !remove;
        if (remove) {
          month = day = null;
          share = false;
          remind = true;
        }
      });
      notice(
          context, tr(context, remove ? 'Birthday removed' : 'Birthday saved'));
    } catch (e) {
      if (mounted) notice(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    final monthFormat = DateFormat.MMMM(locale);
    final days = month == null ? 31 : DateTime(2000, month! + 1, 0).day;
    return Frame(
      title: tr(context, 'Birthday'),
      child: ListView(padding: const EdgeInsets.all(16), children: [
        if (loading)
          const LinearProgressIndicator()
        else if (error != null) ...[
          Note('$error', tone: NoteTone.error),
          TextButton(onPressed: load, child: const EchoLabel('Retry')),
        ] else ...[
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
                flex: 2,
                child: DropdownButtonFormField<int>(
                  isExpanded: true,
                  value: month,
                  decoration: InputDecoration(labelText: tr(context, 'Month')),
                  items: [
                    for (int i = 1; i <= 12; i++)
                      DropdownMenuItem(
                          value: i,
                          child: Text(monthFormat.format(DateTime(2000, i)))),
                  ],
                  onChanged: busy
                      ? null
                      : (value) => setState(() {
                            month = value;
                            if (day != null &&
                                value != null &&
                                day! > DateTime(2000, value + 1, 0).day)
                              day = null;
                          }),
                )),
            const SizedBox(width: 8),
            Expanded(
                child: DropdownButtonFormField<int>(
              key: ValueKey(month),
              isExpanded: true,
              value: day,
              decoration: InputDecoration(labelText: tr(context, 'Day')),
              items: [
                for (int i = 1; i <= days; i++)
                  DropdownMenuItem(value: i, child: Text('$i'))
              ],
              onChanged: busy ? null : (value) => setState(() => day = value),
            )),
          ]),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: remind,
            title: const EchoLabel(
                'Receive a private birthday greeting from Echo'),
            onChanged: busy ? null : (value) => setState(() => remind = value),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: share,
            title: const EchoLabel('Share my birthday in groups'),
            subtitle: const EchoLabel(
                'Current and future groups you join can see your birthday on the day. Only the month and day are saved.'),
            onChanged: busy ? null : (value) => setState(() => share = value),
          ),
          if (busy) const LinearProgressIndicator(),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: busy || month == null || day == null ? null : save,
            child: const EchoLabel('Save birthday'),
          ),
          if (saved)
            TextButton(
              onPressed: busy
                  ? null
                  : () async {
                      if (await confirm(
                              context,
                              tr(context, 'Remove birthday'),
                              tr(context,
                                  'Remove your birthday and stop future reminders?')) &&
                          mounted) {
                        await save(remove: true);
                      }
                    },
              child: const EchoLabel('Remove birthday'),
            ),
        ],
      ]),
    );
  }
}

class GroupBirthdaysPage extends StatefulWidget {
  const GroupBirthdaysPage({super.key, required this.api, required this.group});
  final SankofaApi api;
  final String group;

  @override
  State<GroupBirthdaysPage> createState() => _GroupBirthdaysState();
}

class _GroupBirthdaysState extends State<GroupBirthdaysPage> {
  Future<Json>? birthdays;
  bool sending = false;
  final pending = <String, String>{};

  void load() {
    final locale = Localizations.localeOf(context).languageCode;
    setState(() {
      birthdays = widget.api
          .request('groups/${widget.group}/birthdays/?language=$locale')
          .then(obj);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (birthdays == null) load();
  }

  Future<void> choose(Json person) async {
    if (sending) return;
    final choices = obj(person['templates']);
    final template = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          children: [
            Text(tr(c, 'Choose a birthday wish'),
                style: Theme.of(c).textTheme.titleMedium),
            for (final item in choices.entries)
              ListTile(
                leading: const Icon(Icons.cake_outlined),
                title: Text('${item.value}'),
                onTap: () => Navigator.pop(c, item.key),
              ),
          ],
        ),
      ),
    );
    if (!mounted || template == null || sending) return;
    final recipient = person['user_id'] as String;
    final language = Localizations.localeOf(context).languageCode;
    final key = '$recipient:$template:$language';
    final clientId = pending.putIfAbsent(key, () => const Uuid().v4());
    setState(() => sending = true);
    try {
      await widget.api.request(
        'groups/${widget.group}/birthday-wishes/',
        method: 'POST',
        replayable: true,
        data: {
          'recipient': recipient,
          'template': template,
          'language': language,
          'client_id': clientId,
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) notice(context, e);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => Frame(
        title: tr(context, 'Birthdays'),
        child: FutureBuilder<Json>(
          future: birthdays,
          builder: (c, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                  child: TextButton(
                      onPressed: load, child: const EchoLabel('Retry')));
            }
            final data = snapshot.data ?? {};
            final people = rows(data);
            if (people.isEmpty)
              return const Center(
                  child: EchoLabel('No birthdays to celebrate today'));
            return ListView(
              padding: const EdgeInsets.all(12),
              children: [
                if (sending) const LinearProgressIndicator(),
                if (data['can_post'] == false)
                  const EchoLabel('Only group admins can post in this group.'),
                for (final person in people)
                  ListTile(
                    leading: const Icon(Icons.cake_outlined),
                    title: Text(personName(person)),
                    subtitle: Text('@${person['username']}'),
                    trailing: person['user_id'] == widget.api.userId
                        ? null
                        : Row(mainAxisSize: MainAxisSize.min, children: [
                            if (data['can_post'] == true)
                              IconButton(
                                tooltip: tr(c, 'Post birthday wish'),
                                onPressed:
                                    sending ? null : () => choose(person),
                                icon: const Icon(Icons.edit_outlined),
                              ),
                            if (data['gifts_available'] == true)
                              IconButton(
                                tooltip: tr(c, 'Send a birthday gift'),
                                onPressed: sending
                                    ? null
                                    : () => go(
                                        c,
                                        BirthdayGiftsPage(
                                          api: widget.api,
                                          group: widget.group,
                                          person: person,
                                        )),
                                icon: const Icon(Icons.redeem_outlined),
                              ),
                          ]),
                  ),
              ],
            );
          },
        ),
      );
}

class BirthdayGiftsPage extends StatefulWidget {
  const BirthdayGiftsPage(
      {super.key,
      required this.api,
      required this.group,
      required this.person});
  final SankofaApi api;
  final String group;
  final Json person;

  @override
  State<BirthdayGiftsPage> createState() => _BirthdayGiftsState();
}

class _BirthdayGiftsState extends State<BirthdayGiftsPage> {
  bool busy = false;
  String get path => 'groups/${widget.group}/birthday-gifts/';

  Future<void> send(Json gift) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final id = gift['id'] as String;
      final price = '${gift['price']}';
      final currency = '${gift['currency']}';
      final coins = gift['coin_cost'] as int;
      final recipient = personName(widget.person);
      final accepted = await confirm(
        context,
        tr(context, 'Send a birthday gift'),
        '${gift['name']} · $coins ${tr(context, 'coins')} · $price $currency\n'
        '@${widget.person['username']} · $recipient\n\n'
        '${tr(context, 'Echo debits your wallet. The recipient gets 70%, Echo gets 20%, and the creator pool gets 10%.')}',
      );
      if (!accepted || !mounted) return;
      final key = '${widget.group}:${widget.person['user_id']}:$id';
      final clientId = await widget.api.birthdayGiftRequestId(key);
      if (!mounted) return;
      await widget.api.request(path, method: 'POST', replayable: true, data: {
        'client_id': clientId,
        'gift_id': id,
        'recipient': widget.person['user_id'],
        'expected_price': price,
        'expected_coins': coins,
      });
      await widget.api.clearBirthdayGiftRequest(key, clientId);
      if (mounted) {
        notice(context, tr(context, 'Birthday gift sent'));
        Navigator.pop(context);
      }
    } catch (error) {
      if (mounted) notice(context, error);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Frame(
        title: tr(context, 'Birthday gifts'),
        child: Column(children: [
          if (busy) const LinearProgressIndicator(),
          Expanded(
              child: PageList(
            api: widget.api,
            path: path,
            empty: tr(context, 'No birthday gifts available'),
            tile: (gift, _) => ListTile(
              leading: const Icon(Icons.redeem_outlined),
              title: Text('${gift['name']}'),
              subtitle: Text(
                  '${gift['coin_cost']} ${tr(context, 'coins')} · ${gift['price']} ${gift['currency']}'),
              enabled: !busy,
              onTap: busy ? null : () => send(gift),
            ),
          )),
        ]),
      );
}
