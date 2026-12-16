import 'package:flutter/material.dart';

import 'api.dart';
import 'language.dart';
import 'ui.dart';

double singleLineTextWidth(
    BuildContext context, String label, TextStyle? style) {
  final painter = TextPainter(
    text: TextSpan(text: tr(context, label), style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

class EchoPrimaryAction extends StatelessWidget {
  const EchoPrimaryAction({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    required this.showLabel,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final background = AppTheme.navigationAccent(scheme);
    final foreground = AppTheme.onNavigationAccent(scheme);
    const shape = RoundedRectangleBorder(
      borderRadius: BorderRadiusDirectional.only(
        topStart: Radius.circular(24),
        topEnd: Radius.circular(16),
        bottomStart: Radius.circular(16),
        bottomEnd: Radius.circular(24),
      ),
    );
    if (!showLabel) {
      return IconButton.filled(
        tooltip: tr(context, label),
        style: IconButton.styleFrom(
          shape: shape,
          backgroundColor: background,
          foregroundColor: foreground,
        ),
        icon: Icon(icon, size: 20),
        onPressed: onPressed,
      );
    }
    return FilledButton.icon(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: EchoSpace.md),
        shape: shape,
        backgroundColor: background,
        foregroundColor: foreground,
      ),
      icon: Icon(icon, size: 20),
      label: EchoLabel(label),
    );
  }
}

class EchoAction {
  const EchoAction(
    this.label,
    this.icon,
    this.onPressed, {
    this.selected = false,
    this.tooltip,
    this.warmHighlight = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool selected;
  final bool warmHighlight;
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
                  customBorder: const StadiumBorder(),
                  child: ConstrainedBox(
                    constraints:
                        const BoxConstraints(minHeight: EchoSpace.touch),
                    child: Center(
                      child: _EchoActionLabel(
                        action: action,
                        style: style,
                        inline: inline,
                        showLabel: showLabel,
                        scheme: scheme,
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

class _EchoActionLabel extends StatelessWidget {
  const _EchoActionLabel({
    required this.action,
    required this.style,
    required this.inline,
    required this.showLabel,
    required this.scheme,
  });

  final EchoAction action;
  final TextStyle style;
  final bool inline, showLabel;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final selectedInk = action.warmHighlight
        ? scheme.onTertiaryContainer
        : scheme.onSecondaryContainer;
    final color = action.selected
        ? selectedInk
        : action.onPressed == null
            ? scheme.onSurface.withOpacity(.38)
            : scheme.onSurfaceVariant;
    final fill = action.warmHighlight
        ? scheme.tertiaryContainer
        : scheme.secondaryContainer;
    return AnimatedContainer(
      duration: EchoMotion.duration(context, EchoMotion.quick),
      decoration: ShapeDecoration(
        color: action.selected ? fill : Colors.transparent,
        shape: const StadiumBorder(),
      ),
      padding: EdgeInsets.symmetric(horizontal: inline ? 2 : 0, vertical: 2),
      child: Flex(
        direction: inline ? Axis.horizontal : Axis.vertical,
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSwitcher(
            duration: EchoMotion.duration(context, EchoMotion.quick),
            child: Icon(action.icon,
                key: ValueKey((action.icon, action.selected)),
                size: 19,
                color: color),
          ),
          if (showLabel) ...[
            SizedBox(width: inline ? 3 : 0, height: inline ? 0 : 3),
            Text(tr(context, action.label),
                maxLines: 1,
                softWrap: false,
                style: style.copyWith(color: color)),
          ],
        ],
      ),
    );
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
    this.titleScale = 1,
  });

  final SankofaApi api;
  final Json person;
  final String title, preview, timestamp;
  final VoidCallback onOpen;
  final VoidCallback? onOptions;
  final int unread;
  final bool muted;
  final double titleScale;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(EchoSpace.md),
      side: BorderSide(color: scheme.outlineVariant),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: EchoSpace.xs),
      child: Material(
        shape: shape,
        clipBehavior: Clip.antiAlias,
        animationDuration: EchoMotion.duration(context, EchoMotion.quick),
        color: unread > 0 ? scheme.secondaryContainer : scheme.surface,
        child: InkWell(
          onTap: onOpen,
          onLongPress: onOptions,
          child: ConstrainedBox(
            constraints:
                const BoxConstraints(minHeight: EchoSpace.conversationHeight),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: EchoSpace.md, vertical: EchoSpace.sm),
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
                          fontSize:
                              (theme.textTheme.titleMedium?.fontSize ?? 16) *
                                  titleScale,
                          fontWeight:
                              unread > 0 ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: EchoSpace.xs),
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
                                      label: Text(
                                          unread > 99 ? '99+' : '$unread')),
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
          constraints: const BoxConstraints(minHeight: EchoSpace.touch),
          contentPadding: const EdgeInsets.symmetric(
              horizontal: EchoSpace.md, vertical: EchoSpace.md),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide:
                BorderSide(color: Theme.of(context).colorScheme.outline),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: BorderSide(
              color: Theme.of(context).colorScheme.primary,
              width: 2,
            ),
          ),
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
