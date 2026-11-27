import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../api.dart';
import '../language.dart';
import '../ui.dart';
import 'clip.dart';

const feedAudiences = {
  'private': 'Only me',
  'contacts': 'My contacts',
  'followers': 'Followers',
  'public': 'Everyone on ${EchoBrand.name}',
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

enum EchoComposerMedia { photos, video }

Future<bool> composeCommunity(BuildContext context, SankofaApi api,
        {Json? item,
        required bool story,
        EchoComposerMedia? initialMedia}) async =>
    await go<bool>(
        context,
        CommunityComposer(
            api: api, item: item, story: story, initialMedia: initialMedia)) ??
    false;

class CommunityComposer extends StatefulWidget {
  const CommunityComposer(
      {super.key,
      required this.api,
      required this.story,
      this.item,
      this.draft,
      this.initialMedia});
  final SankofaApi api;
  final bool story;
  final Json? item, draft;
  final EchoComposerMedia? initialMedia;

  @override
  State<CommunityComposer> createState() => _ComposerState();
}

class _ComposerState extends State<CommunityComposer> {
  Json get source => widget.item ?? widget.draft ?? const {};
  String get initialAudience =>
      source['audience'] as String? ?? (widget.story ? 'contacts' : 'private');
  late final body = TextEditingController(text: source['body'] as String?);
  late String audience = initialAudience;
  late final initialContacts = Set<String>.from(
      widget.item?['selected_contacts_for_owner'] as List? ?? []);
  late final selected = {...initialContacts};
  late final attachments = <DraftAttachment>[
    for (final item in rows(widget.draft?['attachments']))
      DraftAttachment(
          base64Decode(item['bytes'] as String), item['video'] == true, {
        ...obj(item['trim']),
        if (obj(item['trim'])['cover_bytes'] is String)
          'cover_bytes':
              base64Decode(obj(item['trim'])['cover_bytes'] as String),
      }),
  ];
  late bool allowDownloads = source['allow_video_downloads'] == true;
  late bool allowPhotosDownload = source['allow_photo_downloads'] == true;
  late bool allowCards = source['allow_card_exports'] == true;
  bool get hasPhoto =>
      attachments.any((item) => !item.video) ||
      rows(widget.item?['media']).any((item) => item['kind'] == 'photo');
  bool get hasDraft =>
      !widget.story && widget.item == null && widget.api.canSaveEchoDrafts;
  bool get hasContent => body.text.trim().isNotEmpty || attachments.isNotEmpty;
  bool get hasChanges =>
      (widget.item == null && hasContent) ||
      body.text != (source['body'] ?? '') ||
      audience != initialAudience ||
      (hasVideo &&
          allowDownloads != (source['allow_video_downloads'] == true)) ||
      (hasPhoto &&
          allowPhotosDownload != (source['allow_photo_downloads'] == true)) ||
      (!widget.story && allowCards != (source['allow_card_exports'] == true)) ||
      (audience == 'selected' &&
          (selected.length != initialContacts.length ||
              !selected.containsAll(initialContacts)));
  bool get hasVideo =>
      attachments.any((item) => item.video) ||
      rows(widget.item?['media']).any((item) => item['kind'] == 'video');
  final picker = ImagePicker();
  late final publishKey = widget.draft?['id'] as String? ?? const Uuid().v4();
  bool busy = false, choosing = false, askingToLeave = false;
  String? error;
  String progress = '';
  double? uploadProgress;

  @override
  void initState() {
    super.initState();
    final media = widget.initialMedia;
    if (media == null || widget.item != null || widget.draft != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || choosing || ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      choose(media == EchoComposerMedia.photos
          ? 'photo_gallery'
          : 'video_gallery');
    });
  }

  @override
  void dispose() {
    body.dispose();
    super.dispose();
  }

  Future<void> choose(String kind) async {
    setState(() {
      choosing = true;
      error = null;
    });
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
        files = await picker.pickMultiImage(
            maxWidth: 1600, maxHeight: 1600, imageQuality: 84);
      }
      if (files.isEmpty || !mounted) return;
      if (files.length + attachments.length > (widget.story ? 1 : 6)) {
        throw ApiException(widget.story
            ? 'Choose one status attachment.'
            : 'Choose up to six Echo attachments.');
      }
      final added = <DraftAttachment>[];
      for (final file in files) {
        if (await file.length() > 24 * 1024 * 1024) {
          throw ApiException('Choose a file smaller than 24 MB.');
        }
        final bytes = await file.readAsBytes();
        if (!mounted) return;
        if (video) {
          final trim = await go<Json>(
              context, ClipPage(load: () async => bytes, edit: true));
          if (trim != null) added.add(DraftAttachment(bytes, true, trim));
        } else {
          added.add(DraftAttachment(bytes, false));
        }
      }
      final size = [...attachments, ...added].fold<int>(
          0,
          (count, item) =>
              count +
              item.bytes.length +
              ((item.trim['cover_bytes'] as Uint8List?)?.length ?? 0));
      if (size > 40 * 1024 * 1024)
        throw ApiException('Choose attachments under 40 MB in total.');
      if (mounted) setState(() => attachments.addAll(added));
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => choosing = false);
    }
  }

  Future<void> editClip(DraftAttachment attachment) async {
    final change = await go<Json>(
        context,
        ClipPage(
            load: () async => attachment.bytes,
            edit: true,
            initial: attachment.trim));
    if (change == null || !mounted) return;
    final old = attachment.uploaded;
    setState(() {
      attachment.trim = change;
      attachment.uploaded = null;
    });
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
      setState(() {
        selected.clear();
        selected.addAll(found);
      });
    }
  }

  Future<void> saveDraft({bool confirmed = false}) async {
    if (busy || choosing) return;
    final keep = confirmed ||
        await confirm(context, EchoWords.saveDraft,
            'This draft will be saved on this device.');
    if (!keep || !mounted) return;
    setState(() {
      busy = true;
      uploadProgress = null;
      progress = 'Saving draft…';
    });
    await attempt(context, () async {
      await widget.api.saveEchoDraft(publishKey, {
        'body': body.text,
        'audience': audience,
        'allow_video_downloads': allowDownloads,
        'allow_photo_downloads': allowPhotosDownload,
        'allow_card_exports': allowCards,
        'attachments': [
          for (final file in attachments)
            {
              'bytes': base64Encode(file.bytes),
              'video': file.video,
              'trim': {
                for (final field in file.trim.entries)
                  field.key: field.value is Uint8List
                      ? base64Encode(field.value as Uint8List)
                      : field.value
              },
            }
        ],
      });
      if (mounted) {
        notice(context, 'Your Echo has been saved as a draft.');
        Navigator.of(context).pop(false);
      }
    });
    if (mounted) setState(() => busy = false);
  }

  Future<void> leaveDraft() async {
    if (askingToLeave) return;
    askingToLeave = true;
    final canSave = hasDraft && hasContent;
    final action = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
              title: const Text('Unsaved changes'),
              content: Text(canSave
                  ? 'Save your Echo on this device or discard these changes.'
                  : 'Your changes will be lost if you discard them.'),
              scrollable: true,
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Keep editing')),
                FilledButton(
                  style: FilledButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.error,
                      foregroundColor: Theme.of(context).colorScheme.onError),
                  onPressed: () => Navigator.pop(context, 'discard'),
                  child: const Text('Discard changes'),
                ),
                if (canSave)
                  FilledButton(
                      onPressed: () => Navigator.pop(context, 'save'),
                      child: const Text('Save draft')),
              ],
            ));
    askingToLeave = false;
    if (!mounted) return;
    if (action == 'discard') Navigator.of(context).pop(false);
    if (action == 'save') await saveDraft(confirmed: true);
  }

  void moveAttachment(DraftAttachment attachment, int delta) {
    final from = attachments.indexOf(attachment);
    final to = from + delta;
    if (from < 0 || to < 0 || to >= attachments.length) return;
    setState(() {
      attachments.removeAt(from);
      attachments.insert(to, attachment);
    });
  }

  Future<void> publish() async {
    if (busy || choosing) return;
    if (body.text.trim().isEmpty &&
        attachments.isEmpty &&
        (widget.item?['media'] as List? ?? []).isEmpty) {
      setState(() => error = 'Add a photo, video, or caption.');
      return;
    }
    if (audience == 'selected' && selected.isEmpty) {
      setState(() => error = 'Choose at least one contact.');
      return;
    }
    setState(() {
      error = null;
      busy = true;
      progress =
          widget.story ? 'Publishing status…' : EchoWords.publishProgress;
      uploadProgress = null;
    });
    final collection = widget.story ? 'stories' : 'social/posts';
    try {
      for (var i = 0; i < attachments.length; i++) {
        final attachment = attachments[i];
        if (attachment.uploaded != null) continue;
        if (mounted)
          setState(
              () => progress = 'Uploading ${i + 1} of ${attachments.length}…');
        final result = obj(await widget.api.upload(
          'social/media/',
          attachment.bytes,
          attachment.video ? 'clip.mp4' : 'photo',
          attachment.video ? 'video/mp4' : 'application/octet-stream',
          fields: {
            'kind': attachment.video ? 'video' : 'photo',
            for (final entry in attachment.trim.entries)
              if (entry.key != 'cover_bytes') entry.key: entry.value
          },
          videoCover: attachment.trim['cover_bytes'] as Uint8List?,
          responseTimeout: const Duration(seconds: 150),
          onProgress: (fraction) {
            if (!mounted || !busy) return;
            setState(() {
              uploadProgress = fraction == 1 ? null : fraction;
              if (fraction == 1) progress = 'Processing attachment ${i + 1}…';
            });
          },
        ));
        attachment.uploaded = result['id'] as String;
      }
      if (mounted)
        setState(() => progress =
            widget.story ? 'Publishing status…' : EchoWords.publishProgress);
      final item = widget.item;
      await widget.api.request(
        item == null ? '$collection/' : '$collection/${item['id']}/',
        method: item == null ? 'POST' : 'PATCH',
        replayable: item == null,
        data: {
          'body': body.text.trim(),
          'audience': audience,
          if (hasVideo) 'allow_video_downloads': allowDownloads,
          if (hasPhoto) 'allow_photo_downloads': allowPhotosDownload,
          if (!widget.story) 'allow_card_exports': allowCards,
          if (audience == 'selected') 'selected_ids': selected.toList(),
          if (item == null) ...{
            'media_ids': attachments.map((a) => a.uploaded).toList(),
            'publish_key': publishKey,
          }
        },
      );
      if (widget.draft != null) {
        try {
          await widget.api.deleteEchoDraft(publishKey);
        } catch (_) {}
      }
      if (mounted) {
        setState(() => busy = false);
        if (!widget.story && item == null)
          notice(context, EchoWords.publishSuccess);
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (e is ApiException &&
              e.status == 400 &&
              '$e'.contains('media_ids')) {
            for (final attachment in attachments) {
              attachment.uploaded = null;
            }
          }
          error = e is ApiException && e.isConnectionIssue
              ? 'Connection interrupted. Your draft is still here. Tap ${widget.story ? 'Publish status' : EchoWords.echo} to retry.'
              : widget.story
                  ? '$e'
                  : '${EchoWords.publishFailure}\n$e';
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
    final allowPhotos = attachments.length < (widget.story ? 1 : 6);
    final allowVideo = allowPhotos && !attachments.any((item) => item.video);
    return PopScope(
      canPop: !disabled && !hasChanges,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !disabled && hasChanges) leaveDraft();
      },
      child: Frame(
        title: existing
            ? (widget.story ? 'Edit status' : EchoWords.editEcho)
            : (widget.story ? 'Add to Status' : EchoWords.createEcho),
        child: ListView(padding: const EdgeInsets.all(20), children: [
          TextField(
            controller: body,
            maxLines: 5,
            maxLength: widget.story ? 1000 : 4000,
            enabled: !disabled,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
                labelText: widget.story ? 'Caption' : EchoWords.echo,
                hintText: widget.story ? null : EchoWords.composePrompt),
          ),
          if (!existing) ...[
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(
                onPressed: disabled || !allowPhotos
                    ? null
                    : () => choose('photo_gallery'),
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Photos'),
              ),
              OutlinedButton.icon(
                onPressed: disabled || !allowPhotos
                    ? null
                    : () => choose('photo_camera'),
                icon: const Icon(Icons.photo_camera_outlined),
                label: const Text('Take photo'),
              ),
              OutlinedButton.icon(
                onPressed: disabled || !allowVideo
                    ? null
                    : () => choose('video_gallery'),
                icon: const Icon(Icons.video_library_outlined),
                label: const Text('Video'),
              ),
              OutlinedButton.icon(
                onPressed: disabled || !allowVideo
                    ? null
                    : () => choose('video_camera'),
                icon: const Icon(Icons.videocam_outlined),
                label: const Text('Record video'),
              ),
            ]),
            for (final attachment in attachments)
              ListTile(
                leading: attachment.video
                    ? const Icon(Icons.movie_outlined)
                    : Image.memory(attachment.bytes,
                        width: 64,
                        height: 52,
                        cacheWidth: 192,
                        fit: BoxFit.cover),
                title: Text(attachment.video ? 'Edit video' : 'Photo'),
                subtitle: attachment.video
                    ? Text(attachment.trim['cover_bytes'] != null
                        ? 'Custom cover photo'
                        : 'Cover at ${attachment.trim['cover_time']} s into clip')
                    : null,
                onTap: disabled || !attachment.video
                    ? null
                    : () => editClip(attachment),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (attachments.length > 1)
                    PopupMenuButton<int>(
                      enabled: !disabled,
                      tooltip: 'Reorder attachment',
                      onSelected: (delta) => moveAttachment(attachment, delta),
                      itemBuilder: (_) => [
                        if (attachments.first != attachment)
                          const PopupMenuItem(
                              value: -1, child: Text('Move earlier')),
                        if (attachments.last != attachment)
                          const PopupMenuItem(
                              value: 1, child: Text('Move later')),
                      ],
                    ),
                  IconButton(
                    tooltip: 'Remove media',
                    onPressed: disabled
                        ? null
                        : () => setState(() => attachments.remove(attachment)),
                    icon: const Icon(Icons.close),
                  ),
                ]),
              ),
          ],
          DropdownButtonFormField<String>(
            value: audience,
            decoration: InputDecoration(
                labelText:
                    widget.story ? 'Audience' : EchoWords.echoVisibility),
            isExpanded: true,
            items: audiences.entries
                .map((entry) => DropdownMenuItem(
                      value: entry.key,
                      child: Text(entry.value),
                    ))
                .toList(),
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
              subtitle: const Text(
                  'People in this audience can save a copy to their device.'),
              value: allowDownloads,
              onChanged: disabled
                  ? null
                  : (value) => setState(() => allowDownloads = value),
            ),
          if (hasPhoto)
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Allow picture downloads'),
                subtitle: const Text('Exports credit you on the picture.'),
                value: allowPhotosDownload,
                onChanged: disabled
                    ? null
                    : (value) => setState(() => allowPhotosDownload = value)),
          if (!widget.story)
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Allow text and card sharing'),
                subtitle: const Text(
                    'People who can view this Echo can share its text or create a card with your name.'),
                value: allowCards,
                onChanged: disabled
                    ? null
                    : (value) => setState(() => allowCards = value)),
          if (widget.story)
            const Note('Your status is visible to this audience for 24 hours.'),
          if (error != null) Note(error!, tone: NoteTone.error),
          if (busy) ...[
            LinearProgressIndicator(
                value: uploadProgress, semanticsLabel: progress),
            Text(progress)
          ],
          const SizedBox(height: 12),
          FilledButton(
            onPressed: disabled ? null : publish,
            child: Text(existing
                ? 'Save changes'
                : widget.story
                    ? 'Publish status'
                    : EchoWords.echo),
          ),
          if (hasDraft)
            TextButton(
                onPressed: disabled || !hasContent ? null : saveDraft,
                child: const Text('Save draft')),
        ]),
      ),
    );
  }
}

class ContactSelection extends StatefulWidget {
  const ContactSelection(
      {super.key,
      required this.api,
      this.initial = const {},
      this.multiple = false});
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
        fab: widget.multiple
            ? FloatingActionButton.extended(
                onPressed: () => Navigator.pop(context, selected),
                label: const EchoLabel('Done'),
                icon: const Icon(Icons.check),
              )
            : null,
        child: PageList(
          api: widget.api,
          path: 'contacts/',
          empty: 'No contacts yet',
          hint: 'Add people from the Community or Chats screen.',
          tile: (person, _) {
            final id = person['user_id'] as String;
            if (!widget.multiple) {
              return ListTile(
                title: Text(personName(person)),
                onTap: () => Navigator.pop(context, {id}),
              );
            }
            return CheckboxListTile(
              title: Text(personName(person)),
              value: selected.contains(id),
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
