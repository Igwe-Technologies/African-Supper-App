import 'package:flutter/material.dart';
import '../api.dart';
import '../ui.dart';
import 'chat.dart';
import 'community.dart';

Future<void> startChat(BuildContext c, SankofaApi api, Json p) =>
    attempt(c, () async {
      final conv = obj(await api.request('messaging/conversations/',
          method: 'POST', data: {'user_id': p['user_id']}));
      if (c.mounted)
        await go(
            c,
            ChatPage(
                api: api, id: conv['id'], title: personName(p), person: p));
    });

class PeoplePage extends StatefulWidget {
  const PeoplePage({super.key, required this.api, this.select});
  final SankofaApi api;
  final Future<void> Function(Json)? select;
  @override
  State<PeoplePage> createState() => _PeopleState();
}

class _PeopleState extends State<PeoplePage> {
  final query = TextEditingController();
  String path = 'contacts/';
  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  void search() => setState(() => path = query.text.trim().isEmpty
      ? 'contacts/'
      : 'profiles/search/?q=${Uri.encodeQueryComponent(query.text.trim())}');
  @override
  Widget build(BuildContext c) => Frame(
      title: widget.select == null ? 'People' : 'Choose a person',
      child: Column(children: [
        Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
                controller: query,
                decoration: InputDecoration(
                    labelText: 'Username or full phone number',
                    suffixIcon: IconButton(
                        tooltip: 'Search',
                        onPressed: search,
                        icon: const Icon(Icons.search))),
                onSubmitted: (_) => search())),
        Expanded(
            child: PageList(
                api: widget.api,
                path: path,
                empty: 'Find your people',
                hint: 'Use a username or full number, such as +23276000000. Phone matches require discovery to be enabled; unverified numbers do not prove identity.',
                tile: (p, reload) => Card(
                    child: ListTile(
                        leading: Avatar(personName(p)),
                        title: Text(personName(p)),
                        subtitle: Text('@${p['username']}'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          if (widget.select != null) {
                            await attempt(c, () async {
                              await widget.select!(p);
                              if (c.mounted) Navigator.pop(c);
                            });
                          } else {
                            await go(c,
                                PersonPage(api: widget.api, id: p['user_id']));
                            reload();
                          }
                        }))))
      ]));
}

class PersonPage extends StatefulWidget {
  const PersonPage({super.key, required this.api, required this.id});
  final SankofaApi api;
  final String id;
  @override
  State<PersonPage> createState() => _PersonState();
}

class _PersonState extends State<PersonPage> {
  Json? person;
  bool following = false, canFollow = false;
  String? error;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    load();
    loadFollowing();
  }

  Future<void> loadFollowing() async {
    if (widget.id == widget.api.userId) return;
    try {
      final data = obj(await widget.api.request("social/follow/${widget.id}/"));
      if (mounted) setState(() {
        following = data['following'] == true;
        canFollow = data['can_follow'] == true;
      });
    } catch (_) {
      if (mounted) setState(() => canFollow = false);
    }
  }

  Future<void> load() async {
    try {
      final p = obj(await widget.api.request('profiles/${widget.id}/'));
      if (mounted)
        setState(() {
          person = p;
          error = null;
        });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Profile',
      child: person == null
          ? Center(
              child: error == null
                  ? const CircularProgressIndicator()
                  : TextButton(onPressed: load, child: Text(error!)))
          : ListView(padding: const EdgeInsets.all(24), children: [
              Center(child: Avatar(personName(person!))),
              const SizedBox(height: 20),
              Text(personName(person!),
                  textAlign: TextAlign.center,
                  style: Theme.of(c).textTheme.headlineSmall),
              Text('@${person!['username']}', textAlign: TextAlign.center),
              if (person!['avatar_url'] != null)
                SizedBox(
                    height: 180,
                    child: PrivateImage(
                        api: widget.api, url: person!['avatar_url'])),
              if (person!['bio'] != null) Note('${person!['bio']}'),
              if (person!['location_text'] != null)
                Text('${person!['location_text']}'),
              const SizedBox(height: 24),
              FilledButton.icon(
                  onPressed: person!['can_message'] == true
                      ? () => startChat(c, widget.api, person!)
                      : null,
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text('Message')),
              OutlinedButton(
                onPressed: () => go(c, ProfilePostsPage(api: widget.api, userId: widget.id)),
                child: const Text('Posts and reposts')),
              if ((following || canFollow) && person!['is_blocked_by_me'] != true)
                OutlinedButton(
                  onPressed: busy ? null : () async {
                    setState(() => busy = true);
                    await attempt(c, () async {
                      final data = obj(await widget.api.request('social/follow/${widget.id}/',
                        method: following ? 'DELETE' : 'POST'));
                      if (mounted) setState(() => following = data['following'] == true);
                    });
                    if (mounted) setState(() => busy = false);
                  },
                  child: Text(following ? 'Unfollow' : 'Follow')),
              if (widget.id != widget.api.userId &&
                  person!['is_blocked_by_me'] != true)
                OutlinedButton(
                    onPressed: busy
                        ? null
                        : () async {
                            setState(() => busy = true);
                            await attempt(c, () async {
                              await widget.api.request('contacts/',
                                  method: 'POST', data: {'user_id': widget.id});
                              if (c.mounted)
                                notice(c, 'Added to your contacts.');
                            });
                            if (mounted) setState(() => busy = false);
                          },
                    child: const Text('Add to contacts')),
              if (widget.id != widget.api.userId) ...[
                TextButton(
                    onPressed: () async {
                      final blocked = person!['is_blocked_by_me'] == true;
                      if (await confirm(
                              c,
                              blocked
                                  ? 'Unblock this person?'
                                  : 'Block this person?',
                              blocked
                                  ? 'Your privacy settings will apply again.'
                                  : 'They will no longer be able to message you or view your private profile.') &&
                          c.mounted)
                        await attempt(c, () async {
                          await widget.api.request(
                              blocked
                                  ? 'profiles/block/${widget.id}/'
                                  : 'profiles/block/',
                              method: blocked ? 'DELETE' : 'POST',
                              data: blocked ? null : {'user_id': widget.id});
                          await load();
                        });
                    },
                    child: Text(person!['is_blocked_by_me'] == true
                        ? 'Unblock'
                        : 'Block')),
                TextButton(
                    onPressed: () => report(c, widget.api, 'user', widget.id),
                    child: const Text('Report this person'))
              ]
            ]));
}
