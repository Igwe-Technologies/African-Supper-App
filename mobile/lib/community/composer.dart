import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../api.dart';
import '../ui.dart';
import 'clip.dart';

const feedAudiences = {
  'private': 'Only me',
  'contacts': 'My contacts',
  'followers': 'Followers',
  'public': 'Everyone on Sankofa Connect',
};
const storyAudiences = {
  'private': 'Only me',
  'contacts': 'My contacts',
  'selected': 'Selected contacts',
};

class DraftAttachment {
  DraftAttachment(this.bytes, this.video, [this.trim = const {}]);
  final Uint8List bytes;
  final bool video;
  Json trim;
  String? uploaded;
}

Future<bool> composeCommunity(BuildContext context, SankofaApi api,
    {Json? item, required bool story}) async =>
    await go<bool>(context, CommunityComposer(api: api, item: item, story: story)) ?? false;

class CommunityComposer extends StatefulWidget {
  const CommunityComposer({super.key, required this.api, required this.story, this.item});
  final SankofaApi api;
  final bool story;
  final Json? item;

  @override
  State<CommunityComposer> createState() => _ComposerState();
}

class _ComposerState extends State<CommunityComposer> {
  late final body = TextEditingController(text: widget.item?['body'] as String?);
  late String audience = widget.item?['audience'] as String? ?? (widget.story ? 'contacts' : 'private');
  late final selected = Set<String>.from(widget.item?['selected_contacts_for_owner'] as List? ?? []);
  final attachments = <DraftAttachment>[];
  late bool allowDownloads = widget.item?['allow_video_downloads'] == true;
  bool get hasVideo => attachments.any((item) => item.video) ||
      rows(widget.item?['media']).any((item) => item['kind'] == 'video');
  final picker = ImagePicker();
  final publishKey = const Uuid().v4();
  bool busy = false, choosing = false;
  String? error;
  String progress = '';

  @override
  void dispose() {
    body.dispose();
    super.dispose();
  }

  Future<void> choose(String kind) async {
    setState(() { choosing = true; error = null; });
    try {
      final video = kind.startsWith('video');
      final camera = kind.endsWith('camera');
      final List<XFile> files;
      if (video) {
        final picked = await picker.pickVideo(
          source: camera ? ImageSource.camera : ImageSource.gallery,
          maxDuration: const Duration(seconds: 90),
        );
        files = picked == null ? [] : [picked];
      } else if (camera || widget.story) {
        final picked = await picker.pickImage(
          source: camera ? ImageSource.camera : ImageSource.gallery,
          maxWidth: 1600,
          maxHeight: 1600,
          imageQuality: 84,
        );
        files = picked == null ? [] : [picked];
      } else {
        files = await picker.pickMultiImage(maxWidth: 1600, maxHeight: 1600, imageQuality: 84);
      }
      if (files.isEmpty || !mounted) return;
      if (files.length + attachments.length > (widget.story ? 1 : 6)) {
        throw ApiException('Choose up to six feed photos or one story photo.');
      }
      final added = <DraftAttachment>[];
      for (final file in files) {
        if (await file.length() > 24 * 1024 * 1024) {
          throw ApiException('Choose a file smaller than 24 MB.');
        }
        final bytes = await file.readAsBytes();
        if (!mounted) return;
        if (video) {
          final trim = await go<Json>(context, ClipPage(load: () async => bytes, edit: true));
          if (trim != null) added.add(DraftAttachment(bytes, true, trim));
        } else {
          added.add(DraftAttachment(bytes, false));
        }
      }
      if (mounted) setState(() => attachments.addAll(added));
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => choosing = false);
    }
  }

  Future<void> editClip(DraftAttachment attachment) async {
    final change = await go<Json>(context, ClipPage(
      load: () async => attachment.bytes, edit: true, initial: attachment.trim));
    if (change == null || !mounted) return;
    final old = attachment.uploaded;
    setState(() { attachment.trim = change; attachment.uploaded = null; });
    if (old != null) {
      try {
        await widget.api.request('social/media/$old/', method: 'DELETE');
      } catch (_) {
        // Unused uploads expire automatically.
      }
    }
  }

  Future<void> chooseContacts() async {
    final found = await go<Set<String>>(
      context,
      ContactSelection(api: widget.api, initial: selected, multiple: true),
    );
    if (found != null && mounted) {
      setState(() { selected.clear(); selected.addAll(found); });
    }
  }

  Future<void> publish() async {
    if (body.text.trim().isEmpty && attachments.isEmpty &&
        (widget.item?['media'] as List? ?? []).isEmpty) {
      setState(() => error = 'Add a photo, video, or caption.');
      return;
    }
    if (audience == 'selected' && selected.isEmpty) {
      setState(() => error = 'Choose at least one contact.');
      return;
    }
    setState(() { error = null; busy = true; });
    final collection = widget.story ? 'stories' : 'social/posts';
    try {
      for (var i = 0; i < attachments.length; i++) {
        final attachment = attachments[i];
        if (attachment.uploaded != null) continue;
        if (mounted) setState(() => progress = 'Uploading ${i + 1} of ${attachments.length}…');
        final result = obj(await widget.api.upload(
          'social/media/', attachment.bytes,
          attachment.video ? 'clip.mp4' : 'photo',
          attachment.video ? 'video/mp4' : 'application/octet-stream',
          fields: {'kind': attachment.video ? 'video' : 'photo',
            for (final entry in attachment.trim.entries)
              if (entry.key != 'cover_bytes') entry.key: entry.value},
          videoCover: attachment.trim['cover_bytes'] as Uint8List?,
          responseTimeout: const Duration(seconds: 150),
        ));
        attachment.uploaded = result['id'] as String;
      }
      if (mounted) setState(() => progress = 'Publishing…');
      final item = widget.item;
      await widget.api.request(
        item == null ? '$collection/' : '$collection/${item['id']}/',
        method: item == null ? 'POST' : 'PATCH',
        data: {
          'body': body.text.trim(),
          'audience': audience,
          if (hasVideo) 'allow_video_downloads': allowDownloads,
          if (audience == 'selected') 'selected_ids': selected.toList(),
          if (item == null) ...{
            'media_ids': attachments.map((a) => a.uploaded).toList(),
            'publish_key': publishKey,
          }
        },
      );
      if (mounted) {
        setState(() => busy = false);
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (e is ApiException && e.status == 400 && '$e'.contains('media_ids')) {
            for (final attachment in attachments) {
              attachment.uploaded = null;
            }
          }
          error = '$e';
          busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final audiences = widget.story ? storyAudiences : feedAudiences;
    final existing = widget.item != null;
    final disabled = busy || choosing;
    final allowPhotos = attachments.every((m) => !m.video) &&
        attachments.length < (widget.story ? 1 : 6);
    return PopScope(
      canPop: !disabled,
      child: Frame(
        title: existing ? 'Edit ${widget.story ? 'status' : 'post'}' :
            (widget.story ? 'Add to Status' : 'Create a Post'),
        child: ListView(padding: const EdgeInsets.all(20), children: [
          if (!existing) ...[
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(
                onPressed: disabled || !allowPhotos ? null : () => choose('photo_gallery'),
                icon: const Icon(Icons.photo_library_outlined), label: const Text('Photos'),
              ),
              OutlinedButton.icon(
                onPressed: disabled || !allowPhotos ? null : () => choose('photo_camera'),
                icon: const Icon(Icons.photo_camera_outlined), label: const Text('Take photo'),
              ),
              OutlinedButton.icon(
                onPressed: disabled || attachments.isNotEmpty ? null : () => choose('video_gallery'),
                icon: const Icon(Icons.video_library_outlined), label: const Text('Video'),
              ),
              OutlinedButton.icon(
                onPressed: disabled || attachments.isNotEmpty ? null : () => choose('video_camera'),
                icon: const Icon(Icons.videocam_outlined), label: const Text('Record video'),
              ),
            ]),
            for (final attachment in attachments)
              ListTile(
                leading: attachment.video
                    ? const Icon(Icons.movie_outlined)
                    : Image.memory(attachment.bytes, width: 64, height: 52, fit: BoxFit.cover),
                title: Text(attachment.video ? 'Edit video' : 'Photo'),
                subtitle: attachment.video ? Text(attachment.trim['cover_bytes'] != null
                  ? 'Custom cover photo' : 'Cover at ${attachment.trim['cover_time']} s into clip') : null,
                onTap: disabled || !attachment.video ? null : () => editClip(attachment),
                trailing: IconButton(
                  tooltip: 'Remove media',
                  icon: const Icon(Icons.close),
                  onPressed: disabled ? null : () => setState(() => attachments.remove(attachment)),
                ),
              ),
          ],
          const SizedBox(height: 16),
          TextField(
            controller: body, maxLines: 5, maxLength: widget.story ? 1000 : 4000,
            enabled: !disabled, decoration: InputDecoration(labelText: hasVideo ? 'Post caption' : 'Caption'),
          ),
          DropdownButtonFormField<String>(
            value: audience, decoration: const InputDecoration(labelText: 'Audience'),
            isExpanded: true,
            items: audiences.entries.map((entry) => DropdownMenuItem(
              value: entry.key, child: Text(entry.value),
            )).toList(),
            onChanged: disabled ? null : (v) => setState(() => audience = v!),
          ),
          if (audience == 'selected')
            TextButton.icon(
              onPressed: disabled ? null : chooseContacts,
              icon: const Icon(Icons.people_outline),
              label: Text('Choose contacts (${selected.length})'),
            ),
          if (hasVideo)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Allow video downloads'),
              subtitle: const Text('People in this audience can save a copy to their device.'),
              value: allowDownloads,
              onChanged: disabled ? null : (value) => setState(() => allowDownloads = value),
            ),
          if (widget.story) const Note('Your status is visible to this audience for 24 hours.'),
          if (error != null) Note(error!),
          if (busy) ...[const LinearProgressIndicator(), Text(progress)],
          const SizedBox(height: 12),
          FilledButton(
            onPressed: disabled ? null : publish,
            child: Text(existing ? 'Save changes' : 'Publish to ${audiences[audience]}'),
          ),
        ]),
      ),
    );
  }
}

class ContactSelection extends StatefulWidget {
  const ContactSelection({super.key, required this.api, this.initial = const {}, this.multiple = false});
  final SankofaApi api;
  final Set<String> initial;
  final bool multiple;

  @override
  State<ContactSelection> createState() => _ContactSelectionState();
}

class _ContactSelectionState extends State<ContactSelection> {
  late final selected = {...widget.initial};

  @override
  Widget build(BuildContext context) => Frame(
    title: widget.multiple ? 'Select contacts' : 'Send in chat',
    fab: widget.multiple ? FloatingActionButton.extended(
      onPressed: () => Navigator.pop(context, selected),
      label: const Text('Done'),
      icon: const Icon(Icons.check),
    ) : null,
    child: PageList(
      api: widget.api, path: 'contacts/',
      empty: 'No contacts yet', hint: 'Add people from the Community or Chats screen.',
      tile: (person, _) {
        final id = person['user_id'] as String;
        if (!widget.multiple) {
          return ListTile(
            title: Text(personName(person)),
            onTap: () => Navigator.pop(context, {id}),
          );
        }
        return CheckboxListTile(
          title: Text(personName(person)), value: selected.contains(id),
          onChanged: (v) => setState(() {
            if (v == true) {
              selected.add(id);
            } else {
              selected.remove(id);
            }
          }),
        );
      },
    ),
  );
}
