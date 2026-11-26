import 'package:flutter/material.dart';

import 'api.dart';
import 'language.dart';
import 'ui.dart';

class EchoAction {
  const EchoAction(
    this.label,
    this.icon,
    this.onPressed, {
    this.selected = false,
    this.tooltip,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool selected;
  final String? tooltip;
}

class EchoEngagementRow extends StatelessWidget {
  const EchoEngagementRow({super.key, required this.actions});
  final List<EchoAction> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final style =
        theme.textTheme.labelMedium!.copyWith(fontSize: 11, height: 1.12);
    final scaler = MediaQuery.textScalerOf(context);

    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth / actions.length;
      final painter = TextPainter(
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      );
      var labelWidth = 0.0;
      for (final action in actions) {
        painter.text = TextSpan(text: tr(context, action.label), style: style);
        painter.layout();
        if (painter.width > labelWidth) labelWidth = painter.width;
      }
      painter.dispose();
      final inline = labelWidth + 26 <= width;
      final showLabel =
          labelWidth + 4 <= width && (inline || scaler.scale(11) <= 20);
      return Row(children: [
        for (final action in actions)
          Expanded(
            child: Semantics(
              label: tr(context, action.tooltip ?? action.label),
              button: true,
              selected: action.selected,
              enabled: action.onPressed != null,
              onTap: action.onPressed,
              excludeSemantics: true,
              child: Tooltip(
                message: tr(context, action.tooltip ?? action.label),
                child: InkWell(
                  onTap: action.onPressed,
                  borderRadius: BorderRadius.circular(EchoSpace.sm),
                  child: ConstrainedBox(
                    constraints:
                        const BoxConstraints(minHeight: EchoSpace.touch),
                    child: Center(
                      child: Flex(
                        direction: inline ? Axis.horizontal : Axis.vertical,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AnimatedSwitcher(
                            duration:
                                EchoMotion.duration(context, EchoMotion.quick),
                            child: Icon(
                              action.icon,
                              key: ValueKey((action.icon, action.selected)),
                              size: 19,
                              color: action.onPressed == null
                                  ? scheme.onSurface.withOpacity(.38)
                                  : action.selected
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                            ),
                          ),
                          if (showLabel) ...[
                            SizedBox(
                                width: inline ? 3 : 0, height: inline ? 0 : 3),
                            Text(
                              tr(context, action.label),
                              maxLines: 1,
                              softWrap: false,
                              style: style.copyWith(
                                color: action.onPressed == null
                                    ? scheme.onSurface.withOpacity(.38)
                                    : action.selected
                                        ? scheme.primary
                                        : scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]);
    });
  }
}

class EchoConversationRow extends StatelessWidget {
  const EchoConversationRow({
    super.key,
    required this.api,
    required this.person,
    required this.title,
    required this.preview,
    required this.onOpen,
    this.onOptions,
    this.timestamp = '',
    this.unread = 0,
    this.muted = false,
  });

  final SankofaApi api;
  final Json person;
  final String title, preview, timestamp;
  final VoidCallback onOpen;
  final VoidCallback? onOptions;
  final int unread;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: AppTheme.warmCanvas(context),
      child: InkWell(
        onTap: onOpen,
        onLongPress: onOptions,
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.symmetric(
              horizontal: EchoSpace.md, vertical: EchoSpace.sm),
          decoration: BoxDecoration(
            border: Border(
                bottom: BorderSide(color: theme.colorScheme.outlineVariant)),
          ),
          child: Row(children: [
            PhotoAvatar(api: api, person: person, size: 46),
            const SizedBox(width: EchoSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight:
                          unread > 0 ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    preview,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight:
                          unread > 0 ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
            if (timestamp.isNotEmpty || unread > 0 || muted) ...[
              const SizedBox(width: EchoSpace.sm),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 100),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (timestamp.isNotEmpty)
                      Text(timestamp,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall),
                    if (unread > 0 || muted)
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        if (muted)
                          Icon(Icons.notifications_off_outlined,
                              size: 15,
                              color: theme.colorScheme.onSurfaceVariant,
                              semanticLabel: 'Muted'),
                        if (unread > 0)
                          Padding(
                            padding: const EdgeInsets.only(
                                left: EchoSpace.xs, top: 2),
                            child: Semantics(
                              label: '$unread unread messages',
                              excludeSemantics: true,
                              child: Badge(
                                  label: Text(unread > 99 ? '99+' : '$unread')),
                            ),
                          ),
                      ]),
                  ],
                ),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

class EchoCompactSearch extends StatelessWidget {
  const EchoCompactSearch({
    super.key,
    required this.controller,
    required this.label,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        maxLength: 60,
        decoration: InputDecoration(
          hintText: tr(context, label),
          counterText: '',
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
              horizontal: EchoSpace.md, vertical: EchoSpace.sm),
          prefixIcon: const Icon(Icons.search_outlined, size: 20),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: tr(context, 'Clear search'),
                  onPressed: () {
                    controller.clear();
                    onChanged('');
                  },
                  icon: const Icon(Icons.close, size: 20),
                ),
        ),
      );
}

String messagePreview(Json message, {String empty = 'No messages yet'}) {
  if (message['is_deleted'] == true) return 'Message deleted';
  final body = '${message['body'] ?? ''}'.trim();
  if (body.isNotEmpty) return body;
  return switch (message['message_type']) {
    'voice_note' => 'Voice message',
    'image' => 'Photo',
    'video' => 'Video',
    'document' => 'Attachment',
    _ => empty,
  };
}
