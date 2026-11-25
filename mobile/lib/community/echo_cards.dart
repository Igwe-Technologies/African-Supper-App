import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show Bidi;
import 'package:share_plus/share_plus.dart';

import '../api.dart';
import '../ui.dart';
import 'save_video.dart';

enum EchoCardDesign {
  cream('Cream', AppColors.background, AppColors.textPrimary),
  green('Forest', Color(0xFF155744), Colors.white),
  ink('Ink', AppColors.textPrimary, Colors.white);

  const EchoCardDesign(this.label, this.background, this.foreground);
  final String label;
  final Color background, foreground;
}

const _cardWidth = 900.0;
const _cardHeight = 1125.0;
const _textWidth = 752.0;
const _textHeight = 684.0;
const _bodyStyle = TextStyle(fontSize: 40, height: 1.34);

bool canShareWrittenEcho(SankofaApi api, Json echo) {
  final body = echo['body'];
  return body is String &&
      body.trim().isNotEmpty &&
      (echo['author'] == api.userId || echo['allow_card_exports'] == true);
}

Future<Json> _writtenEcho(SankofaApi api, String id) async {
  final source = obj(await api.request('social/posts/$id/card/'));
  final body = source['body'];
  if (body is! String || body.trim().isEmpty) {
    throw ApiException('This Echo has no written text to share.');
  }
  return source;
}

Rect? echoShareOrigin(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

Future<ShareResult?> shareWrittenEcho(
    BuildContext context, SankofaApi api, String id) async {
  final source = await _writtenEcho(api, id);
  if (!context.mounted) return null;
  return Share.share(source['body'] as String,
      sharePositionOrigin: echoShareOrigin(context));
}

TextPainter _painter(String text, TextStyle style, {int? maxLines}) =>
    TextPainter(
        text: TextSpan(text: text, style: style),
        maxLines: maxLines,
        ellipsis: maxLines == null ? null : '…',
        textDirection: Bidi.detectRtlDirectionality(text)
            ? TextDirection.rtl
            : TextDirection.ltr);

List<String> splitEchoCardText(String text) {
  final graphemes = text.characters.toList();
  final pages = <String>[];
  var start = 0;
  while (start < graphemes.length) {
    var low = start + 1;
    var high = graphemes.length;
    var end = low;
    while (low <= high) {
      final middle = (low + high) ~/ 2;
      final painter =
          _painter(graphemes.sublist(start, middle).join(), _bodyStyle)
            ..layout(maxWidth: _textWidth);
      final fits = painter.height <= _textHeight;
      painter.dispose();
      if (fits) {
        end = middle;
        low = middle + 1;
      } else {
        high = middle - 1;
      }
    }
    if (end < graphemes.length) {
      // Prefer a word break, but preserve every original character.
      for (var i = end; i > end - 24 && i > start + 1; i--) {
        if (graphemes[i - 1].trim().isEmpty) {
          end = i;
          break;
        }
      }
    }
    pages.add(graphemes.sublist(start, end).join());
    start = end;
  }
  return pages;
}

Future<ui.Image> _decode(Uint8List bytes, int width) async {
  final codec = await ui.instantiateImageCodec(bytes, targetWidth: width);
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

Future<List<Uint8List>> renderEchoCards(Json source, EchoCardDesign design,
    {required bool includeDate, Uint8List? avatar}) async {
  final pages = splitEchoCardText(source['body'] as String);
  final creator = obj(source['creator']);
  final username = '@${creator['username']}';
  final name = personName(creator);
  final logo = await _decode(
      (await rootBundle.load(EchoBrand.mark)).buffer.asUint8List(), 96);
  ui.Image? portrait;
  try {
    if (avatar != null) {
      try {
        portrait = await _decode(avatar, 116);
      } catch (_) {}
    }
    final results = <Uint8List>[];
    for (var i = 0; i < pages.length; i++) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final paint = Paint()..isAntiAlias = true;
      canvas.drawColor(design.background, BlendMode.src);
      canvas.drawRect(const Rect.fromLTWH(0, 0, _cardWidth, 10),
          paint..color = AppColors.gold);
      const face = Rect.fromLTWH(66, 63, 96, 96);
      canvas.save();
      canvas.clipPath(Path()..addOval(face));
      canvas.drawRect(face, paint..color = AppColors.gold);
      if (portrait != null) {
        final side =
            portrait.width < portrait.height ? portrait.width : portrait.height;
        canvas.drawImageRect(
            portrait,
            Rect.fromCenter(
                center: Offset(portrait.width / 2, portrait.height / 2),
                width: side.toDouble(),
                height: side.toDouble()),
            face,
            paint);
      }
      canvas.restore();

      void label(String text, double x, double y, double maxWidth, double size,
          {bool bold = false, int? maxLines = 1, Color? color}) {
        final painter = _painter(
            text,
            TextStyle(
                color: color ?? design.foreground,
                fontSize: size,
                height: 1.34,
                fontWeight: bold ? FontWeight.w700 : FontWeight.normal),
            maxLines: maxLines)
          ..layout(minWidth: maxWidth, maxWidth: maxWidth);
        painter.paint(canvas, Offset(x, y));
        painter.dispose();
      }

      final muted = design.foreground.withOpacity(.76);
      if (portrait == null)
        label(name.characters.first.toUpperCase(), 100, 83, 57, 36,
            bold: true, color: AppColors.textPrimary);
      label(name, 185, 64, 625, 37, bold: true);
      label(username, 185, 116, 625, 27, color: muted);
      label(pages[i], 74, 212, _textWidth, _bodyStyle.fontSize!,
          maxLines: null);
      canvas.drawRect(const Rect.fromLTWH(74, 933, _textWidth, 2),
          paint..color = muted.withOpacity(.28));
      const mark = Rect.fromLTWH(74, 972, 72, 72);
      canvas.save();
      canvas.clipPath(Path()..addOval(mark));
      canvas.drawImageRect(
          logo,
          Rect.fromLTWH(0, 0, logo.width.toDouble(), logo.height.toDouble()),
          mark,
          paint..filterQuality = FilterQuality.medium);
      canvas.restore();
      label(EchoWords.cardAttribution, 171, 972, 550, 27, bold: true);
      if (includeDate)
        label(dateLabel(source['created_at']), 171, 1014, 520, 21,
            color: muted);
      if (pages.length > 1)
        label('${i + 1} / ${pages.length}', 746, 1014, 80, 22, bold: true);
      final picture = recorder.endRecording();
      try {
        final image =
            await picture.toImage(_cardWidth.toInt(), _cardHeight.toInt());
        try {
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          results.add(png!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      } finally {
        picture.dispose();
      }
    }
    return results;
  } finally {
    logo.dispose();
    portrait?.dispose();
  }
}

class EchoCardPage extends StatefulWidget {
  const EchoCardPage({
    super.key,
    required this.api,
    required this.id,
    required this.link,
    required this.openOriginal,
  });

  final SankofaApi api;
  final String id;
  final String? link;
  final Future<void> Function(BuildContext) openOriginal;

  @override
  State<EchoCardPage> createState() => _CardState();
}

enum _CardAction { shareText, copyText, copyLink, original }

class _CardState extends State<EchoCardPage> {
  EchoCardDesign design = EchoCardDesign.cream;
  bool date = true, busy = false;
  int index = 0;
  final pager = PageController();
  late Future<List<Uint8List>> preview = load();

  Future<List<Uint8List>> load() async {
    final currentDesign = design;
    final currentDate = date;
    final source = await _writtenEcho(widget.api, widget.id);
    final url = obj(source['creator'])['avatar_url'];
    Uint8List? avatar;
    if (url is String) {
      try {
        avatar = await widget.api.download(url);
      } catch (_) {
        // The original author still appears with an initial if the avatar is unavailable.
      }
    }
    return renderEchoCards(source, currentDesign,
        includeDate: currentDate, avatar: avatar);
  }

  void refresh() {
    if (pager.hasClients) pager.jumpToPage(0);
    setState(() {
      index = 0;
      preview = load();
    });
  }

  Future<void> perform(Future<void> Function() operation) async {
    if (busy) return;
    setState(() => busy = true);
    await attempt(context, operation);
    if (mounted) setState(() => busy = false);
  }

  Future<void> exportCard({required bool share}) => perform(() async {
        final current = index;
        // Recheck permission and use the author's latest text when exporting.
        final cards = await load();
        if (!mounted || cards.isEmpty) return;
        String filename(int i) => 'echo-${widget.id}-card-${i + 1}.png';
        if (share) {
          await Share.shareXFiles([
            for (var i = 0; i < cards.length; i++)
              XFile.fromData(cards[i],
                  name: filename(i), mimeType: 'image/png'),
          ],
              fileNameOverrides: List.generate(cards.length, filename),
              sharePositionOrigin: echoShareOrigin(context));
        } else {
          final page = current.clamp(0, cards.length - 1).toInt();
          final saved =
              await saveMedia(cards[page], filename(page), 'image/png');
          if (saved && mounted) notice(context, 'Echo Card saved.');
        }
      });

  Future<void> runOption(_CardAction action) => perform(() async {
        switch (action) {
          case _CardAction.shareText:
            await shareWrittenEcho(context, widget.api, widget.id);
          case _CardAction.copyText:
            final source = await _writtenEcho(widget.api, widget.id);
            if (!mounted) return;
            await Clipboard.setData(
                ClipboardData(text: source['body'] as String));
            if (mounted) notice(context, 'Original text copied.');
          case _CardAction.copyLink:
            final link = widget.link;
            if (link == null) return;
            await _writtenEcho(widget.api, widget.id);
            if (!mounted) return;
            await Clipboard.setData(ClipboardData(text: link));
            if (mounted) notice(context, 'Echo link copied.');
          case _CardAction.original:
            await widget.openOriginal(context);
        }
      });

  @override
  void dispose() {
    pager.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Frame(
      title: 'Echo Card',
      actions: [
        PopupMenuButton<_CardAction>(
          tooltip: 'More options',
          enabled: !busy,
          onSelected: runOption,
          itemBuilder: (_) => [
            const PopupMenuItem(
                value: _CardAction.shareText,
                child: Text('Share written text')),
            const PopupMenuItem(
                value: _CardAction.copyText, child: Text('Copy Original Text')),
            if (widget.link != null)
              const PopupMenuItem(
                  value: _CardAction.copyLink,
                  child: Text(EchoWords.copyEchoLink)),
            const PopupMenuItem(
                value: _CardAction.original,
                child: Text(EchoWords.viewOriginal)),
          ],
        ),
      ],
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.center,
            children: [
              PopupMenuButton<EchoCardDesign>(
                tooltip: 'Select Card Design',
                enabled: !busy,
                initialValue: design,
                onSelected: (value) {
                  design = value;
                  refresh();
                },
                itemBuilder: (_) => [
                  for (final option in EchoCardDesign.values)
                    PopupMenuItem(value: option, child: Text(option.label)),
                ],
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                  child: Text('${design.label} design',
                      style: theme.textTheme.labelLarge),
                ),
              ),
              FilterChip(
                label: const Text('Show date'),
                selected: date,
                onSelected: busy
                    ? null
                    : (value) {
                        date = value;
                        refresh();
                      },
              ),
            ],
          ),
        ),
        if (busy) const LinearProgressIndicator(),
        Expanded(
          child: FutureBuilder<List<Uint8List>>(
            future: preview,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(
                    child: CircularProgressIndicator.adaptive());
              }
              final cards = snapshot.data;
              if (cards == null || cards.isEmpty) {
                return Center(
                  child: TextButton(
                    onPressed: refresh,
                    child: const Text('Echo Card unavailable · Retry'),
                  ),
                );
              }
              return Column(children: [
                Expanded(
                  child: PageView.builder(
                    controller: pager,
                    itemCount: cards.length,
                    onPageChanged: (value) => setState(() => index = value),
                    itemBuilder: (_, page) => Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      child: Image.memory(
                        cards[page],
                        fit: BoxFit.contain,
                        semanticLabel:
                            'Echo Card ${page + 1} of ${cards.length}',
                      ),
                    ),
                  ),
                ),
                if (cards.length > 1)
                  Text('${index + 1} of ${cards.length} cards',
                      style: theme.textTheme.bodySmall),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: busy ? null : () => exportCard(share: true),
                        icon: const Icon(Icons.share_outlined),
                        label: Text(cards.length > 1
                            ? 'Share all cards'
                            : 'Share card'),
                      ),
                      OutlinedButton.icon(
                        onPressed: busy ? null : () => exportCard(share: false),
                        icon: const Icon(Icons.download_outlined),
                        label: const Text('Download card'),
                      ),
                    ],
                  ),
                ),
              ]);
            },
          ),
        ),
      ]),
    );
  }
}
