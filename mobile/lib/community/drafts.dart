import 'package:flutter/material.dart';

import '../api.dart';
import '../ui.dart';
import 'composer.dart';

class EchoDraftsPage extends StatefulWidget {
  const EchoDraftsPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<EchoDraftsPage> createState() => _EchoDraftsPageState();
}

class _EchoDraftsPageState extends State<EchoDraftsPage> {
  late Future<List<Json>> drafts = widget.api.echoDrafts();

  void refresh() => setState(() => drafts = widget.api.echoDrafts());

  @override
  Widget build(BuildContext context) => Frame(
      title: EchoWords.echoDrafts,
      child: FutureBuilder<List<Json>>(
          future: drafts,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator.adaptive());
            }
            if (snapshot.hasError) {
              return Center(
                  child: TextButton(
                      onPressed: refresh,
                      child: const Text('Retry loading drafts')));
            }
            final items = snapshot.data ?? [];
            if (items.isEmpty)
              return const Empty('No Echo Drafts yet',
                  'Drafts you save on this device appear here.');
            return ListView.builder(
                itemCount: items.length,
                itemBuilder: (_, index) {
                  final draft = items[index];
                  final id = draft['id'] as String;
                  final body = draft['body'] as String;
                  return ListTile(
                    leading: Icon(draft['status'] == 'draft'
                        ? Icons.edit_note
                        : Icons.upload_file_outlined),
                    title: Text(body.isEmpty ? 'Media draft' : body,
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${switch (draft['status']) {
                      'waiting' => 'Waiting for connection',
                      'paused' => 'Upload paused',
                      'pending' => 'Ready to resume',
                      'failed' => 'Upload failed',
                      _ => 'Draft',
                    }} · ${dateLabel(draft['updated_at'])}'),
                    onTap: () => attempt(context, () async {
                      final saved = await widget.api.readEchoDraft(id);
                      if (!mounted) return;
                      await go<bool>(
                          context,
                          CommunityComposer(
                              api: widget.api, story: false, draft: saved));
                      if (mounted) refresh();
                    }),
                    trailing: IconButton(
                        tooltip: 'Delete draft',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => attempt(context, () async {
                              if (!await confirm(
                                  context,
                                  'Delete this Echo draft?',
                                  'Its local media will be removed.')) return;
                              await widget.api.deleteEchoDraft(id);
                              if (mounted) refresh();
                            })),
                  );
                });
          }));
}
