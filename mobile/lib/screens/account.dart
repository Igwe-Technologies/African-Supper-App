import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';
import 'package:mime/mime.dart';
import '../api.dart';
import '../experience.dart';
import '../language.dart';
import 'birthdays.dart';
import 'media_download_settings.dart';
import '../ui.dart';
import 'chat.dart';
import 'people.dart';
import 'market.dart';
import 'group_invitations.dart';
import 'organizer.dart';
import 'wallet.dart';
import 'staff.dart';
import 'family.dart';
import 'about.dart';
import 'community.dart';
import 'welcome.dart';
import '../community/drafts.dart';

class AccountPage extends StatefulWidget {
  const AccountPage({super.key, required this.api, this.experience});
  final SankofaApi api;
  final EchoExperience? experience;
  @override
  State<AccountPage> createState() => _AccountState();
}

class _AccountState extends State<AccountPage> {
  Json? profile;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final p = obj(await widget.api.request('profiles/me/'));
      if (mounted)
        setState(() {
          profile = p;
          error = null;
        });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Widget link(IconData icon, String title, Widget page,
      {String? detail, bool featured = false}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListTile(
      contentPadding:
          const EdgeInsets.symmetric(horizontal: EchoSpace.md, vertical: 3),
      leading: featured
          ? CircleAvatar(
              radius: 18,
              backgroundColor: scheme.secondaryContainer,
              foregroundColor: scheme.onSecondaryContainer,
              child: Icon(icon, size: 20),
            )
          : Icon(icon, size: 20, color: scheme.primary),
      title: Text(tr(context, title),
          style: featured
              ? theme.textTheme.titleMedium
              : theme.textTheme.bodyMedium),
      subtitle: detail == null ? null : Text(tr(context, detail)),
      trailing: const Icon(Icons.chevron_right, size: 18),
      onTap: () => go(context, page),
    );
  }

  Widget section(BuildContext context, List<Widget> children, {String? title}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: EchoSpace.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
            child: Semantics(
              header: true,
              child: Text(tr(context, title),
                  style: theme.textTheme.titleSmall
                      ?.copyWith(color: scheme.primary)),
            ),
          ),
        Material(
          color: scheme.surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(EchoSpace.panelRadius),
            side: BorderSide(color: scheme.outlineVariant),
          ),
          child: Column(children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const Divider(height: 1, indent: 44, endIndent: 12),
              children[i],
            ],
          ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext c) {
    final api = widget.api;
    final viewer = profile;
    final theme = Theme.of(c);
    final access = obj(api.me['capabilities']);
    final experience = widget.experience;
    return RefreshIndicator(
      onRefresh: load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          if (viewer != null)
            DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(EchoSpace.panelRadius),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(children: [
                        PhotoAvatar(api: api, person: viewer, size: 46),
                        const SizedBox(width: EchoSpace.sm),
                        Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              Text(personName(viewer),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleLarge?.copyWith(
                                      color: theme
                                          .colorScheme.onSecondaryContainer)),
                              if (viewer['username'] is String)
                                Text('@${viewer['username']}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall),
                            ])),
                      ]),
                      if (viewer['bio'] is String &&
                          (viewer['bio'] as String).isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: EchoSpace.xs),
                          child: Text(viewer['bio'] as String,
                              maxLines: 2, overflow: TextOverflow.ellipsis),
                        ),
                      Wrap(spacing: EchoSpace.xs, children: [
                        if (api.userId.isNotEmpty)
                          TextButton(
                              onPressed: () =>
                                  go(c, PersonPage(api: api, id: api.userId)),
                              child: const EchoLabel('View profile')),
                        TextButton.icon(
                          icon: const Icon(Icons.edit_outlined, size: 17),
                          onPressed: () async {
                            await go(
                                c, ProfileEditor(api: api, profile: viewer));
                            if (mounted) await load();
                          },
                          label: const EchoLabel('Edit profile'),
                        ),
                      ]),
                    ]),
              ),
            )
          else if (error != null) ...[
            Note(error!, tone: NoteTone.error),
            TextButton(
                onPressed: load, child: const EchoLabel('Retry profile')),
          ] else
            const LinearProgressIndicator(semanticsLabel: 'Loading profile'),
          section(c, [
            link(Icons.family_restroom, 'Family Link', FamilyPage(api: api),
                featured: true),
            link(Icons.account_balance_wallet_outlined, 'Wallet',
                WalletPage(api: api),
                featured: true),
          ]),
          section(c, title: 'Account and security', [
            link(Icons.shield_outlined, 'Account and data',
                SecurityPage(api: api)),
            link(Icons.devices, 'Signed-in devices', DevicesPage(api: api)),
            link(Icons.lock_outline, 'Privacy', PrivacyPage(api: api),
                detail: 'Who can see or contact you'),
          ]),
          section(c, title: 'Preferences', [
            if (experience != null)
              link(Icons.language, 'Language',
                  LanguagePage(experience: experience)),
            link(Icons.cake_outlined, 'Birthday', BirthdaySettings(api: api)),
            if (experience != null)
              link(Icons.palette_outlined, 'Appearance',
                  AppearancePage(experience: experience)),
            link(Icons.notifications_outlined, 'Notifications',
                NotificationsPage(api: api)),
            link(Icons.alarm_outlined, 'Reminders', RemindersPage(api: api)),
          ]),
          section(c, title: 'Data and storage', [
            if (experience != null)
              link(Icons.data_saver_on, 'Data saver and autoplay',
                  AppearancePage(experience: experience, playback: true)),
            if (api.canSaveEchoDrafts)
              link(Icons.edit_note, EchoWords.echoDrafts,
                  EchoDraftsPage(api: api)),
            if (api.canOpenOffline)
              link(Icons.download_for_offline_outlined, 'Automatic downloads',
                  MediaDownloadSettings(api: api)),
            link(Icons.download_outlined, 'Chat downloads',
                DownloadedAttachmentsPage(api: api)),
          ]),
          section(c, title: 'Connections', [
            link(Icons.contacts_outlined, 'Contacts', ContactsPage(api: api)),
            link(Icons.group_add_outlined, 'Group invitations',
                InvitationsPage(api: api)),
            link(
                Icons.call_outlined, 'Call history', CallHistoryPage(api: api)),
          ]),
          section(c, title: 'Echo activity', [
            if (obj(api.me['features'])['echo_search_and_saves'] == true)
              link(Icons.bookmark_outline, 'Saved Echoes',
                  EchoSearchPage(api: api, saved: true)),
            link(Icons.insights_outlined, 'My Insights',
                MyInsightsPage(api: api)),
          ]),
          section(c, title: 'Marketplace', [
            link(Icons.receipt_long, 'Orders', OrdersPage(api: api)),
            link(Icons.business_outlined, 'Businesses',
                BusinessesPage(api: api)),
          ]),
          section(c, title: 'Support and information', [
            link(Icons.flag_outlined, 'Your reports', ReportsPage(api: api)),
            link(Icons.info_outline, 'About ${EchoBrand.name}',
                const AboutEchoPage()),
            link(Icons.auto_awesome_outlined, 'Getting started',
                EchoIntroduction(finish: () => Navigator.of(c).pop())),
            link(
                Icons.policy_outlined,
                'Privacy policy',
                const EchoPolicyPage(
                    document: 'privacy', title: 'Privacy Policy')),
            link(
                Icons.description_outlined,
                'Terms and conditions',
                const EchoPolicyPage(
                    document: 'terms', title: 'Terms and Conditions')),
            if (access['moderation'] == true)
              link(Icons.admin_panel_settings_outlined, 'Moderation',
                  ModerationPage(api: api)),
            if (access['analytics'] == true)
              link(Icons.bar_chart, 'Overview', AnalyticsPage(api: api)),
          ]),
          const SizedBox(height: EchoSpace.lg),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
                foregroundColor: theme.colorScheme.error),
            icon: const Icon(Icons.logout),
            label: const EchoLabel('Sign out'),
            onPressed: () async {
              if (!await confirm(c, 'Sign out of Echo?',
                  'You can sign in again on this device.')) return;
              try {
                await api.logout();
              } catch (_) {
                if (c.mounted)
                  notice(c,
                      'Signed out locally. Server logout could not be confirmed.');
              }
            },
          ),
        ],
      ),
    );
  }
}

class AppearancePage extends StatelessWidget {
  const AppearancePage(
      {super.key, required this.experience, this.playback = false});
  final EchoExperience experience;
  final bool playback;

  @override
  Widget build(BuildContext context) => Frame(
        title: playback ? 'Data saver and autoplay' : 'Appearance',
        child: ListenableBuilder(
            listenable: experience,
            builder: (context, _) => ListView(
                  padding: const EdgeInsets.all(EchoSpace.lg),
                  children: [
                    const Note('These choices apply on this device.'),
                    if (!playback)
                      Card(
                          child: Column(children: [
                        for (final choice in ThemeMode.values)
                          RadioListTile<ThemeMode>(
                            value: choice,
                            groupValue: experience.theme,
                            title: Text(switch (choice) {
                              ThemeMode.system => 'Match device setting',
                              ThemeMode.light => 'Light',
                              ThemeMode.dark => 'Dark',
                            }),
                            onChanged: (value) {
                              if (value != null) experience.chooseTheme(value);
                            },
                          ),
                      ])),
                    if (!playback)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(EchoSpace.md),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text('Text size',
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                              const SizedBox(height: EchoSpace.xs),
                              Text(
                                  'Adjust display text, chat messages and contact names independently.'),
                              _textScaleControl(
                                context,
                                label: 'App display text',
                                value: experience.displayScale,
                                onChanged: experience.chooseDisplayScale,
                              ),
                              _textScaleControl(
                                context,
                                label: 'Chat message text',
                                value: experience.chatTextScale,
                                onChanged: experience.chooseChatTextScale,
                              ),
                              _textScaleControl(
                                context,
                                label: 'Contact names',
                                value: experience.contactNameScale,
                                onChanged: experience.chooseContactNameScale,
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (playback)
                      Card(
                          child: Column(children: [
                        SwitchListTile(
                          title: const Text('Data saver'),
                          subtitle: const Text(
                              'Wait until you press play before loading videos.'),
                          value: experience.dataSaver,
                          onChanged: experience.chooseDataSaver,
                        ),
                        SwitchListTile(
                          title: const Text('Autoplay videos'),
                          subtitle: Text(experience.dataSaver
                              ? 'Paused while Data saver is on.'
                              : 'Start playback when you open a video.'),
                          value: experience.autoplay && !experience.dataSaver,
                          onChanged: experience.dataSaver
                              ? null
                              : experience.chooseAutoplay,
                        ),
                      ])),
                  ],
                )),
      );

  Widget _textScaleControl(
    BuildContext context, {
    required String label,
    required double value,
    required ValueChanged<double> onChanged,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(child: Text(label)),
            Text('${(value * 100).round()}%'),
          ]),
          Semantics(
            label: label,
            value: '${(value * 100).round()}%',
            child: Slider(
              value: value,
              min: 0.85,
              max: 1.5,
              divisions: 13,
              label: '${(value * 100).round()}%',
              semanticFormatterCallback: (scale) =>
                  '${(scale * 100).round()} percent',
              onChanged: onChanged,
            ),
          ),
        ],
      );
}

class ProfileEditor extends StatefulWidget {
  const ProfileEditor({super.key, required this.api, required this.profile});
  final SankofaApi api;
  final Json profile;
  @override
  State<ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<ProfileEditor> {
  late Json p = widget.profile;
  int avatarRevision = 0;
  bool busy = false;
  Future<void> reload() async {
    final d = obj(await widget.api.request('profiles/me/'));
    if (mounted)
      setState(() {
        p = d;
        avatarRevision++;
      });
  }

  Future<void> avatar() async {
    setState(() => busy = true);
    await attempt(context, () async {
      final f = await openFile(acceptedTypeGroups: const [
        XTypeGroup(label: 'Images', extensions: ['jpg', 'jpeg', 'png', 'webp'])
      ]);
      if (f == null) return;
      if (await f.length() > 5 * 1024 * 1024)
        throw ApiException('Choose an image smaller than 5 MB.');
      final bytes = await f.readAsBytes();
      if (!mounted) return;
      final approved = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Use this profile picture?'),
          content: SizedBox.square(
              dimension: 164,
              child: ClipOval(
                  child:
                      Image.memory(bytes, cacheWidth: 512, fit: BoxFit.cover))),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const EchoLabel('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('Save picture')),
          ],
        ),
      );
      if (approved != true || !mounted) return;

      await widget.api.upload('profiles/me/avatar/', bytes, f.name,
          lookupMimeType(f.name) ?? 'image/jpeg',
          field: 'avatar');
      await reload();
      if (mounted) notice(context, 'Profile picture updated.');
    });
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Edit profile',
      child: ListView(padding: const EdgeInsets.all(24), children: [
        if (p['avatar_url'] != null)
          SizedBox(
              height: 180,
              child: PrivateImage(
                  key: ValueKey('${p['avatar_url']}-$avatarRevision'),
                  api: widget.api,
                  url: p['avatar_url'])),
        TextButton(
            onPressed: busy ? null : avatar,
            child: const Text('Choose profile photo')),
        if (p['avatar_url'] != null)
          TextButton(
              onPressed: () => attempt(c, () async {
                    await widget.api
                        .request('profiles/me/avatar/', method: 'DELETE');
                    await reload();
                  }),
              child: const Text('Remove photo')),
        ListTile(
            title: const Text('Profile details'),
            subtitle: Text('${p['display_name']}\n${p['bio']}'),
            onTap: () async {
              if (await edit(c,
                  title: 'Profile details',
                  description:
                      'Only share a general location. Your privacy settings control visibility.',
                  fields: [
                    Field('display_name', 'Display name',
                        initial: '${p['display_name']}',
                        required: false,
                        max: 50),
                    Field('bio', 'About you',
                        initial: '${p['bio']}',
                        required: false,
                        max: 160,
                        lines: 3),
                    Field('location_text', 'Town or area (optional)',
                        initial: '${p['location_text']}',
                        required: false,
                        max: 100)
                  ], save: (d) async {
                await widget.api
                    .request('profiles/me/', method: 'PATCH', data: d);
              })) await reload();
            }),
        ListTile(
            title: const Text('Username'),
            subtitle: Text('@${p['username']}'),
            onTap: () async {
              if (await edit(c, title: 'Change username', fields: [
                Field('username', 'Username',
                    initial: p['username'],
                    max: 20,
                    validate: (v) => RegExp(r'^[a-z0-9_]{3,20}$').hasMatch(v)
                        ? null
                        : 'Use 3–20 lowercase letters, numbers or underscores')
              ], save: (d) async {
                await widget.api
                    .request('profiles/me/username/', method: 'PUT', data: d);
              })) await reload();
            }),
        ListTile(
            title: const Text('Country'),
            subtitle: const Text('Choose your profile country'),
            onTap: () => attempt(c, () async {
                  final countries = await widget.api.allCountries();
                  if (!c.mounted) return;
                  if (await edit(c, title: 'Profile country', fields: [
                    Field('country', 'Country',
                        initial: '${p['country'] ?? ''}',
                        options: {
                          for (final country in countries)
                            '${country['id']}': '${country['name']}'
                        })
                  ], save: (d) async {
                    await widget.api
                        .request('profiles/me/', method: 'PATCH', data: d);
                  })) await reload();
                }))
      ]));
}

class PrivacyPage extends StatefulWidget {
  const PrivacyPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<PrivacyPage> createState() => _PrivacyState();
}

class _PrivacyState extends State<PrivacyPage> {
  Json? p;
  String? error;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final d = obj(await widget.api.request('profiles/me/privacy/'));
      if (mounted)
        setState(() {
          p = d;
          error = null;
        });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> change(String k, dynamic v) async {
    setState(() => busy = true);
    await attempt(context, () async {
      await widget.api
          .request('profiles/me/privacy/', method: 'PATCH', data: {k: v});
      await load();
    });
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Privacy',
      child: p == null
          ? Center(
              child: error == null
                  ? const CircularProgressIndicator()
                  : TextButton(onPressed: load, child: Text(error!)))
          : ListView(padding: const EdgeInsets.all(24), children: [
              const Note(
                  'Choose who can see you and contact you. Changes apply immediately.'),
              for (final e in {
                'profile_visibility': (
                  'Profile details',
                  'Controls who can see your photo, bio and profile details.'
                ),
                'status_visibility': (
                  'Online status',
                  'Controls who can see when you are online.'
                ),
                'message_permission': (
                  'Messages',
                  'Choose who may start a private chat with you.'
                ),
                'call_permission': (
                  'Calls',
                  'Choose who may invite you to a call where calling is available.'
                ),
              }.entries)
                Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: DropdownButtonFormField<String>(
                        value: p![e.key],
                        decoration: InputDecoration(
                            labelText: e.value.$1,
                            helperText: e.value.$2,
                            helperMaxLines: 3),
                        items: const [
                          DropdownMenuItem(
                              value: 'nobody', child: Text('Nobody')),
                          DropdownMenuItem(
                              value: 'contacts', child: Text('My contacts')),
                          DropdownMenuItem(
                              value: 'everyone', child: Text('Everyone'))
                        ],
                        onChanged: busy
                            ? null
                            : (v) {
                                if (v != null) change(e.key, v);
                              })),
              SwitchListTile(
                  title: const Text('Find me by phone number'),
                  subtitle: const Text(
                      'Allow exact-number search and saved-contact matching when your message settings permit it. Linked numbers may be unverified.'),
                  value: p!['discoverable_by_phone'] == true,
                  onChanged:
                      busy ? null : (v) => change('discoverable_by_phone', v)),
              SwitchListTile(
                  title: const Text('Allow new followers'),
                  subtitle: const Text(
                      'Applies to people who can see your profile details.'),
                  value: p!['allow_followers'] != false,
                  onChanged: busy ? null : (v) => change('allow_followers', v)),
              ListTile(
                  title: const Text('Blocked people'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => go(
                      c,
                      Frame(
                          title: 'Blocked people',
                          child: PageList(
                              api: widget.api,
                              path: 'profiles/blocked/',
                              tile: (p, reload) => ListTile(
                                  title: Text(personName(p)),
                                  trailing: TextButton(
                                      onPressed: () async {
                                        if (await confirm(
                                                c,
                                                'Unblock this person?',
                                                'Your privacy settings apply again.') &&
                                            c.mounted)
                                          await attempt(c, () async {
                                            await widget.api.request(
                                                'profiles/block/${p['user_id']}/',
                                                method: 'DELETE');
                                            reload();
                                          });
                                      },
                                      child: const Text('Unblock')))))))
            ]));
}

class ContactsPage extends StatefulWidget {
  const ContactsPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<ContactsPage> createState() => _ContactsState();
}

class _ContactsState extends State<ContactsPage> {
  final list = GlobalKey<PageListState>();
  @override
  Widget build(BuildContext c) => Frame(
      title: 'Contacts',
      actions: [
        IconButton(
            tooltip: 'Find people',
            onPressed: () async {
              await go(c, PeoplePage(api: widget.api));
              list.currentState?.reload();
            },
            icon: const Icon(Icons.person_add_alt))
      ],
      child: PageList(
          key: list,
          api: widget.api,
          path: 'contacts/',
          header: OutlinedButton.icon(
              onPressed: () => go(c, DiscoverPage(api: widget.api)),
              icon: const Icon(Icons.contact_phone_outlined),
              label: const Text('Find people by phone number')),
          tile: (p, reload) => Card(
              child: ListTile(
                  leading: Avatar(personName(p)),
                  title: Text(personName(p)),
                  subtitle: Text('@${p['username']}'),
                  onTap: () =>
                      go(c, PersonPage(api: widget.api, id: p['user_id'])),
                  trailing: PopupMenuButton<String>(
                      onSelected: (v) async {
                        if (v == 'alias') {
                          if (await edit(c, title: 'Rename contact', fields: [
                            Field('alias', 'Name in your contacts',
                                initial: '${p['alias']}',
                                required: false,
                                max: 50)
                          ], save: (d) async {
                            await widget.api.request('contacts/${p['id']}/',
                                method: 'PATCH', data: d);
                          })) reload();
                        } else if (await confirm(c, 'Remove contact?',
                                'This removes them from your contacts, but does not block them.') &&
                            c.mounted) {
                          await attempt(c, () async {
                            await widget.api.request('contacts/${p['id']}/',
                                method: 'DELETE');
                            reload();
                          });
                        }
                      },
                      itemBuilder: (_) => const [
                            PopupMenuItem(
                                value: 'alias', child: Text('Rename')),
                            PopupMenuItem(
                                value: 'remove', child: Text('Remove'))
                          ])))));
}

class DiscoverPage extends StatefulWidget {
  const DiscoverPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<DiscoverPage> createState() => _DiscoverState();
}

class _DiscoverState extends State<DiscoverPage> {
  final numbers = TextEditingController();
  bool consent = false, busy = false, searched = false;
  List<Json> matches = [];
  @override
  void dispose() {
    numbers.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Find your people',
      child: ListView(padding: const EdgeInsets.all(24), children: [
        const Note(
            'Enter only numbers you want to check, one per line, including the country code. Only people who enabled phone discovery can match. No automatic address-book upload.'),
        TextField(
            controller: numbers,
            maxLines: 6,
            maxLength: 1700,
            keyboardType: TextInputType.multiline,
            decoration:
                const InputDecoration(labelText: 'Phone numbers (+232…)')),
        CheckboxListTile(
            value: consent,
            onChanged:
                busy ? null : (v) => setState(() => consent = v ?? false),
            title: const Text(
                'I agree to send these selected numbers to check for matches.')),
        FilledButton(
            onPressed: !consent || busy
                ? null
                : () async {
                    setState(() => busy = true);
                    await attempt(c, () async {
                      final values = numbers.text
                          .split(RegExp(r'[\s,;]+'))
                          .where((n) => n.isNotEmpty)
                          .toSet()
                          .toList();
                      if (values.isEmpty || values.length > 100)
                        throw ApiException('Enter between 1 and 100 numbers.');
                      final d = await widget.api.request('contacts/discover/',
                          method: 'POST',
                          data: {'consent': true, 'phone_numbers': values});
                      if (mounted)
                        setState(() {
                          matches = rows(obj(d)['matches']);
                          searched = true;
                        });
                      numbers.clear();
                    });
                    if (mounted) setState(() => busy = false);
                  },
            child: Text(busy ? 'Checking…' : 'Find matches')),
        if (searched && matches.isEmpty)
          const Empty(
              'No matches', 'Only people who enabled discovery are shown.'),
        for (final p in matches)
          ListTile(
              title: Text('@${p['username']}'),
              subtitle: Text(
                  '${p['phone_number']}${p['phone_verified'] == true ? '' : ' · Unverified number'}'),
              trailing: TextButton(
                  onPressed: () => attempt(c, () async {
                        await widget.api.request('contacts/',
                            method: 'POST', data: {'user_id': p['user_id']});
                        if (c.mounted) notice(c, 'Contact added.');
                      }),
                  child: const Text('Add')))
      ]));
}

class DevicesPage extends StatelessWidget {
  const DevicesPage({super.key, required this.api});
  final SankofaApi api;
  @override
  Widget build(BuildContext c) => Frame(
      title: 'Signed-in devices',
      child: PageList(
          api: api,
          path: 'auth/devices/?device_id=${api.deviceId}',
          tile: (d, reload) => Card(
              child: ListTile(
                  leading: const Icon(Icons.devices),
                  title: Text(
                      '${d['device_name'] ?? d['platform']}${d['is_current'] == true ? ' · This device' : ''}'),
                  subtitle: Text('Last active ${dateLabel(d['last_seen_at'])}'),
                  trailing: TextButton(
                      onPressed: () async {
                        if (await confirm(c, 'Sign out this device?',
                                'Its access and refresh tokens will be revoked.') &&
                            c.mounted)
                          await attempt(c, () async {
                            await api.request('auth/devices/${d['id']}/',
                                method: 'DELETE');
                            if (d['is_current'] == true)
                              await api.clear();
                            else
                              reload();
                          });
                      },
                      child: const Text('Revoke'))))));
}

class SecurityPage extends StatelessWidget {
  const SecurityPage({super.key, required this.api});
  final SankofaApi api;
  Future<void> verifyEmail(BuildContext c) async {
    String email = '';
    if (await edit(c,
            title: 'Verify email',
            action: 'Send code',
            fields: const [
              Field('email', 'Email address', type: TextInputType.emailAddress)
            ], save: (d) async {
          email = d['email'];
          await api.request('auth/email/verify/request/',
              method: 'POST', data: d);
        }) &&
        c.mounted)
      await edit(c,
          title: 'Confirm email',
          fields: const [Field('code', 'Email verification code', max: 10)],
          save: (d) async {
        await api.request('auth/email/verify/confirm/',
            method: 'POST', data: {...d, 'email': email});
      });
  }

  Future<void> deletion(BuildContext c) async {
    if (!await confirm(c, 'Request account deletion?',
        'Your account will be disabled after you confirm your password. Personal data deletion will be queued. Required transaction records are retained.'))
      return;
    if (!c.mounted) return;
    await attempt(c, () async {
      if (!c.mounted) return;
      final done = await edit(c,
          title: 'Verify deletion request',
          action: 'Disable and request deletion',
          fields: const [
            Field('password', 'Current password', secret: true, max: 128)
          ], save: (d) async {
        await api.request('privacy/deletion/', method: 'POST', data: d);
      });
      if (done) await api.clear();
    });
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Account and data',
      child: ListView(padding: const EdgeInsets.all(16), children: [
        ListTile(
            title: const Text('Phone number and email'),
            subtitle: const Text('Link another way to sign in to this account'),
            onTap: () => go(c, LinkedIdentityPage(api: api))),
        if (const bool.fromEnvironment('ENABLE_EMAIL_OTP'))
          ListTile(
              title: const Text('Verify email address'),
              onTap: () => verifyEmail(c)),
        ListTile(
            title: const Text('Change password'),
            subtitle: const Text('All devices must sign in again afterward.'),
            onTap: () async {
              if (await edit(c, title: 'Change password', fields: const [
                Field('current_password', 'Current password',
                    secret: true, max: 128),
                Field('new_password', 'New password',
                    secret: true, newPassword: true, max: 128)
              ], save: (d) async {
                await api.request('auth/password/change/',
                    method: 'POST', data: d);
              })) await api.clear();
            }),
        ListTile(
            title: const Text('Export your data'),
            onTap: () => go(c, ExportPage(api: api))),
        ListTile(
            title: const Text('Deactivate account'),
            subtitle: const Text('Disable access without requesting erasure.'),
            onTap: () async {
              if (await edit(c,
                  title: 'Deactivate account',
                  action: 'Deactivate',
                  description:
                      'Your account will be disabled. Reactivation requires verification.',
                  fields: const [
                    Field('password', 'Confirm password',
                        secret: true, max: 128)
                  ], save: (d) async {
                await api.request('auth/account/deactivate/',
                    method: 'POST', data: d);
              })) await api.clear();
            }),
        ListTile(
            title: const Text('Delete account'),
            textColor: Colors.red.shade700,
            onTap: () => deletion(c))
      ]));
}

class ExportPage extends StatefulWidget {
  const ExportPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<ExportPage> createState() => _ExportState();
}

class _ExportState extends State<ExportPage> {
  String resource = 'profile';
  int offset = 0;
  bool busy = false;
  @override
  Widget build(BuildContext c) => Frame(
      title: 'Export your data',
      child: ListView(padding: const EdgeInsets.all(24), children: [
        const Note(
            'This export includes your profile, Echoes, sent message text, or contacts. It is not a complete archive of every product or attachment. Saved files are outside Echo’s protection.'),
        DropdownButtonFormField<String>(
            value: resource,
            items: const [
              DropdownMenuItem(value: 'profile', child: Text('Profile')),
              DropdownMenuItem(value: 'posts', child: Text('Your Echoes')),
              DropdownMenuItem(
                  value: 'sent_messages', child: Text('Sent message text')),
              DropdownMenuItem(value: 'contacts', child: EchoLabel('Contacts'))
            ],
            onChanged: busy
                ? null
                : (v) => setState(() {
                      resource = v!;
                      offset = 0;
                    })),
        const SizedBox(height: 20),
        FilledButton(
            onPressed: busy
                ? null
                : () async {
                    setState(() => busy = true);
                    await attempt(c, () async {
                      final d = await widget.api.request(
                          'privacy/export/?resource=$resource&offset=$offset');
                      if (!c.mounted) return;
                      await shareBytes(
                          c,
                          Uint8List.fromList(utf8.encode(
                              const JsonEncoder.withIndent('  ').convert(d))),
                          'sankofa-$resource-$offset.json',
                          'application/json');
                      final next = obj(d)['next_offset'];
                      if (mounted) {
                        if (next != null)
                          setState(() => offset = next);
                        else {
                          setState(() => offset = 0);
                          notice(c, 'Last page prepared.');
                        }
                      }
                    });
                    if (mounted) setState(() => busy = false);
                  },
            child: Text(busy
                ? 'Preparing…'
                : offset == 0
                    ? 'Export selected data'
                    : 'Export next page (from $offset)'))
      ]));
}

class ReportsPage extends StatelessWidget {
  const ReportsPage({super.key, required this.api});
  final SankofaApi api;
  @override
  Widget build(BuildContext c) => Frame(
      title: 'Your reports',
      child: PageList(
          api: api,
          path: 'moderation/reports/',
          tile: (r, _) => Card(
              child: ListTile(
                  leading: const Icon(Icons.flag_outlined),
                  title: Text('${r['reason']}'),
                  subtitle: Text(
                      '${r['target_type']} · ${r['status']} · ${dateLabel(r['created_at'])}')))));
}

class CallHistoryPage extends StatelessWidget {
  const CallHistoryPage({super.key, required this.api});
  final SankofaApi api;
  @override
  Widget build(BuildContext c) => Frame(
      title: 'Call history',
      child: PageList(
          api: api,
          path: 'calls/',
          header: const Note(
              'Live audio and video calls are not available yet. These are invitation records only.'),
          tile: (r, reload) => Card(
              child: ListTile(
                  leading: Icon(r['kind'] == 'video'
                      ? Icons.videocam_outlined
                      : Icons.call_outlined),
                  title: Text(
                      '${r['caller'] == api.userId ? 'Outgoing' : 'Incoming'} · ${r['kind']}'),
                  subtitle:
                      Text('${r['status']} · ${dateLabel(r['expires_at'])}'),
                  trailing: ['ringing', 'accepted'].contains(r['status'])
                      ? TextButton(
                          onPressed: () => attempt(c, () async {
                                await api.request(
                                    'calls/${r['id']}/transition/',
                                    method: 'POST',
                                    data: {'status': 'ended'});
                                reload();
                              }),
                          child: const Text('Dismiss'))
                      : null))));
}

class LinkedIdentityPage extends StatefulWidget {
  const LinkedIdentityPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<LinkedIdentityPage> createState() => _LinkedIdentityState();
}

class _LinkedIdentityState extends State<LinkedIdentityPage> {
  Json? identity;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final value = obj(await widget.api.request('auth/identities/'));
      if (mounted)
        setState(() {
          identity = value;
          error = null;
        });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> link(String field) async {
    final phone = field == 'phone_number';
    final done = await edit(context,
        title: phone ? 'Link phone number' : 'Link email address',
        action: 'Link to my account',
        fields: [
          Field(field,
              phone ? 'Full phone number (e.g. +23276000000)' : 'Email address',
              type: phone ? TextInputType.phone : TextInputType.emailAddress),
          const Field('current_password', 'Current account password',
              secret: true, max: 128),
        ], save: (d) async {
      await widget.api.request('auth/identities/', method: 'POST', data: d);
    });
    if (done) await load();
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Phone number and email',
      child: ListView(padding: const EdgeInsets.all(20), children: [
        const Note(
            'Use your own phone number and email. No OTP is sent yet, so newly linked details are unverified. Sign in with either linked detail and your existing password. Accounts cannot be merged here.'),
        if (error != null) ...[
          Note(error!),
          TextButton(onPressed: load, child: const EchoLabel('Retry'))
        ],
        if (identity == null && error == null)
          const Center(child: CircularProgressIndicator()),
        if (identity != null) ...[
          for (final entry in {
            'phone_number': 'Phone number',
            'email': 'Email address'
          }.entries)
            Card(
                child: ListTile(
                    title: Text(entry.value),
                    subtitle: Text(identity![entry.key] == null ||
                            identity![entry.key] == ''
                        ? 'Not linked'
                        : '${identity![entry.key]} · ${identity![entry.key == 'email' ? 'email_verified' : 'phone_verified'] == true ? 'Verified' : 'Unverified'}'),
                    trailing: identity![entry.key] == null ||
                            identity![entry.key] == ''
                        ? TextButton(
                            onPressed: () => link(entry.key),
                            child: const Text('Link'))
                        : null)),
          const Note(
              'To be found by your number, enable “Find me by phone number” in Privacy settings. Your phone number and email are not added to username search results.'),
        ],
      ]));
}

class LanguagePage extends StatelessWidget {
  const LanguagePage({super.key, required this.experience});
  final EchoExperience experience;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: experience,
        builder: (context, _) => Frame(
          title: tr(context, 'Language'),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const EchoLabel(
                  'Your choice is saved on this device. Some older screens and server messages are still in English.'),
              for (final option in const {
                'system': 'Follow phone language',
                'en': 'English',
                'fr': 'Français',
              }.entries)
                RadioListTile<String>(
                  title: EchoLabel(option.value),
                  value: option.key,
                  groupValue: experience.language,
                  onChanged: (value) {
                    if (value != null) experience.chooseLanguage(value);
                  },
                ),
            ],
          ),
        ),
      );
}
