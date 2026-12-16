import 'package:flutter/material.dart';

import '../api.dart';
import '../ui.dart';

class InvitationsPage extends StatelessWidget {
  const InvitationsPage({super.key, required this.api});
  final SankofaApi api;

  @override
  Widget build(BuildContext context) => Frame(
        title: 'Invitations',
        child: PageList(
          api: api,
          path: 'groups/invitations/',
          empty: 'You’re all caught up',
          hint: 'Group invitations will appear here.',
          tile: (invitation, reload) => Card(
            child: ListTile(
              title: Text('${invitation['name']}'),
              trailing: TextButton(
                onPressed: () => attempt(context, () async {
                  await api.request(
                    'groups/${invitation['group_id']}/accept/',
                    method: 'POST',
                  );
                  reload();
                }),
                child: const Text('Accept'),
              ),
            ),
          ),
        ),
      );
}
