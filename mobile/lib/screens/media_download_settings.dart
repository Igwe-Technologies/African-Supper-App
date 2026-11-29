import 'package:flutter/material.dart';

import '../api.dart';
import '../ui.dart';

class MediaDownloadSettings extends StatefulWidget {
  const MediaDownloadSettings({super.key, required this.api});
  final SankofaApi api;

  @override
  State<MediaDownloadSettings> createState() => _MediaDownloadSettingsState();
}

class _MediaDownloadSettingsState extends State<MediaDownloadSettings> {
  late final Future<Json> settings = widget.api.autoDownloadSettings();
  bool saving = false;
  bool changed = false;

  static const kinds = {
    'image': 'Pictures',
    'voice': 'Voice notes',
    'video': 'Videos',
    'audio': 'Audio',
    'document': 'Documents',
  };
  static const networks = {
    'wifi': 'Wi-Fi',
    'mobile': 'Mobile data',
    'roaming': 'Roaming',
  };

  @override
  Widget build(BuildContext context) => Frame(
        title: 'Automatic downloads',
        child: FutureBuilder<Json>(
          future: settings,
          builder: (context, snapshot) {
            if (snapshot.hasError)
              return const Note('Could not open download preferences.',
                  tone: NoteTone.error);
            final saved = snapshot.data;
            if (saved == null)
              return const Center(child: CircularProgressIndicator());
            return ListView(
              padding: const EdgeInsets.all(EchoSpace.md),
              children: [
                const Note(
                    'Echo downloads selected files in open chats. Echo Data Saver or Android Data Saver can pause automatic downloads.'),
                for (final network in networks.entries)
                  Card(
                    child: ExpansionTile(
                      title: Text(network.value),
                      subtitle: Text((obj(saved[network.key])['kinds'] as List?)
                                  ?.isNotEmpty ==
                              true
                          ? 'Custom selection'
                          : 'Off'),
                      children: [
                        for (final kind in kinds.entries)
                          CheckboxListTile(
                            title: Text(kind.value),
                            value: (obj(saved[network.key])['kinds'] as List?)
                                    ?.contains(kind.key) ==
                                true,
                            onChanged: saving
                                ? null
                                : (value) {
                                    final rule = obj(saved[network.key]);
                                    final types = (rule['kinds'] as List?)
                                            ?.whereType<String>()
                                            .toSet() ??
                                        <String>{};
                                    if (value == true) {
                                      types.add(kind.key);
                                    } else {
                                      types.remove(kind.key);
                                    }
                                    setState(() {
                                      saved[network.key] = {
                                        ...rule,
                                        'kinds': types.toList()
                                      };
                                      changed = true;
                                    });
                                  },
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                          child: DropdownButtonFormField<int>(
                            value:
                                obj(saved[network.key])['limit'] as int? ?? 1,
                            isExpanded: true,
                            decoration: const InputDecoration(
                                labelText: 'Maximum per file'),
                            items: [
                              for (final size in [1, 2, 5, 10, 24])
                                DropdownMenuItem(
                                    value: size, child: Text('$size MB')),
                            ],
                            onChanged: saving
                                ? null
                                : (value) => setState(() {
                                      saved[network.key] = {
                                        ...obj(saved[network.key]),
                                        'limit': value
                                      };
                                      changed = true;
                                    }),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: EchoSpace.md),
                FilledButton(
                  onPressed: saving || !changed
                      ? null
                      : () async {
                          setState(() => saving = true);
                          await attempt(context, () async {
                            await widget.api.setAutoDownloadSettings(saved);
                            if (context.mounted) {
                              notice(context, 'Download preferences saved.');
                              setState(() => changed = false);
                            }
                          });
                          if (mounted) setState(() => saving = false);
                        },
                  child: const Text('Save download preferences'),
                ),
              ],
            );
          },
        ),
      );
}
