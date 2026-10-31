import 'package:flutter/material.dart';
import '../api.dart';
import '../ui.dart';
import 'chat.dart';
import 'people.dart';
import 'organizer.dart';

class GroupsPage extends StatefulWidget {
  const GroupsPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<GroupsPage> createState() => _GroupsState();
}

class _GroupsState extends State<GroupsPage> {
  final list = GlobalKey<PageListState>();
  @override
  Widget build(BuildContext c) => Stack(children: [
        PageList(
            key: list,
            api: widget.api,
            path: 'groups/',
            header: ListTile(
                leading: const Icon(Icons.mail_outline),
                title: const Text('Group invitations'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await go(c, InvitationsPage(api: widget.api));
                  list.currentState?.reload();
                }),
            empty: 'Bring your people together',
            hint: 'Create a group or accept an invitation.',
            tile: (g, reload) => Card(
                child: ListTile(
                    leading:
                        const CircleAvatar(child: Icon(Icons.groups_outlined)),
                    onLongPress: () => remindAbout(c, widget.api, 'group', g['id']),
                    title: Text('${g['name']}'),
                    subtitle: Text(g['owner'] == widget.api.userId
                        ? 'You manage this group'
                        : 'Member'),
                    trailing: IconButton(
                        tooltip: 'Group details',
                        onPressed: () async {
                          await go(c, GroupDetails(api: widget.api, group: g));
                          reload();
                        },
                        icon: const Icon(Icons.info_outline)),
                    onTap: () => go(
                        c,
                        ChatPage(
                            api: widget.api,
                            id: g['id'],
                            title: g['name'],
                            group: true))))),
        Positioned(
            right: 20,
            bottom: 20,
            child: FloatingActionButton.extended(
                onPressed: () async {
                  if (await edit(c,
                      title: 'Create group',
                      fields: const [Field('name', 'Group name', max: 100)],
                      description:
                          'People join only after accepting your invitation.',
                      save: (d) async {
                    await widget.api
                        .request('groups/', method: 'POST', data: d);
                  })) list.currentState?.reload();
                },
                icon: const Icon(Icons.add),
                label: const Text('Create group')))
      ]);
}

class InvitationsPage extends StatelessWidget {
  const InvitationsPage({super.key, required this.api});
  final SankofaApi api;
  @override
  Widget build(BuildContext c) => Frame(
      title: 'Invitations',
      child: PageList(
          api: api,
          path: 'groups/invitations/',
          empty: 'You’re all caught up',
          hint: 'Group invitations will appear here.',
          tile: (i, reload) => Card(
              child: ListTile(
                  title: Text('${i['name']}'),
                  trailing: TextButton(
                      onPressed: () => attempt(c, () async {
                            await api.request('groups/${i['group_id']}/accept/',
                                method: 'POST');
                            reload();
                          }),
                      child: const Text('Accept'))))));
}

class GroupDetails extends StatefulWidget {
  const GroupDetails({super.key, required this.api, required this.group});
  final SankofaApi api;
  final Json group;
  @override
  State<GroupDetails> createState() => _GroupDetailsState();
}

class _GroupDetailsState extends State<GroupDetails> {
  late Json group = widget.group;
  final list = GlobalKey<PageListState>();
  bool get owner => group['owner'] == widget.api.userId;
  @override
  Widget build(BuildContext c) => Frame(
      title: 'Group details',
      child: PageList(
          key: list,
          api: widget.api,
          path: 'groups/${group['id']}/members/',
          header:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${group['name']}',
                style: Theme.of(c).textTheme.headlineSmall),
            if (owner) ...[
              TextButton.icon(
                  onPressed: () => go(
                      c,
                      PeoplePage(
                          api: widget.api,
                          select: (p) async {
                            await widget.api.request(
                                'groups/${group['id']}/invite/',
                                method: 'POST',
                                data: {'user_id': p['user_id']});
                            list.currentState?.reload();
                          })),
                  icon: const Icon(Icons.person_add_alt),
                  label: const Text('Invite a person')),
              TextButton(
                  onPressed: () async {
                    await edit(c, title: 'Rename group', fields: [
                      Field('name', 'Group name',
                          max: 100, initial: group['name'])
                    ], save: (d) async {
                      final changed = obj(await widget.api.request(
                          'groups/${group['id']}/',
                          method: 'PATCH',
                          data: d));
                      if (mounted) setState(() => group = changed);
                    });
                  },
                  child: const Text('Rename'))
            ],
            TextButton(
                onPressed: () async {
                  if (await confirm(
                          c,
                          owner ? 'Delete group?' : 'Leave group?',
                          owner
                              ? 'The group and its messages will be removed.'
                              : 'You will need a new invitation to rejoin.') &&
                      c.mounted)
                    await attempt(c, () async {
                      await widget.api.request(
                          'groups/${group['id']}/${owner ? '' : 'leave/'}',
                          method: owner ? 'DELETE' : 'POST');
                      if (c.mounted) Navigator.pop(c);
                    });
                },
                child: Text(owner ? 'Delete group' : 'Leave group')),
            const Divider(),
            const Text('Members')
          ]),
          tile: (m, reload) => ListTile(
              leading: Avatar(personName(m)),
              title: Text(personName(m)),
              subtitle: Text(m['accepted'] == true ? 'Joined' : 'Invited'),
              trailing: owner && m['user_id'] != widget.api.userId
                  ? IconButton(
                      tooltip: 'Remove member',
                      icon: const Icon(Icons.person_remove_outlined),
                      onPressed: () async {
                        if (await confirm(c, 'Remove this member?',
                                'They will lose access to this group.') &&
                            c.mounted)
                          await attempt(c, () async {
                            await widget.api.request(
                                'groups/${group['id']}/members/${m['user_id']}/',
                                method: 'DELETE');
                            reload();
                          });
                      })
                  : null)));
}
