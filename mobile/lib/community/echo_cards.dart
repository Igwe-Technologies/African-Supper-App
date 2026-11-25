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

const _cardWidth = 720.0;
const _cardHeight = 900.0;
const _textWidth = 600.0;
const _textHeight = 565.0;
const _bodyStyle = TextStyle(fontSize: 30, height: 1.32);

TextPainter _painter(String text, TextStyle style, {int? maxLines}) =>
    TextPainter(text: TextSpan(text: text, style: style), maxLines: maxLines,
      ellipsis: maxLines == null ? null : '…',
      textDirection: Bidi.detectRtlDirectionality(text) ? TextDirection.rtl : TextDirection.ltr);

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
      final painter = _painter(graphemes.sublist(start, middle).join(), _bodyStyle)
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
        if (graphemes[i - 1].trim().isEmpty) { end = i; break; }
      }
    }
    pages.add(graphemes.sublist(start, end).join());
    start = end;
  }
  return pages;
}

Future<ui.Image> _decode(Uint8List bytes, int width) async {
  final codec = await ui.instantiateImageCodec(bytes, targetWidth: width);
  try { return (await codec.getNextFrame()).image; } finally { codec.dispose(); }
}

Future<List<Uint8List>> renderEchoCards(Json source, EchoCardDesign design,
    {required bool includeDate, Uint8List? avatar}) async {
  final pages = splitEchoCardText(source['body'] as String);
  final creator = obj(source['creator']);
  final username = '@${creator['username']}';
  final name = personName(creator);
  final logo = await _decode((await rootBundle.load(EchoBrand.logo)).buffer.asUint8List(), 80);
  ui.Image? portrait;
  try {
    if (avatar != null) {
      try { portrait = await _decode(avatar, 116); } catch (_) {}
    }
    final results = <Uint8List>[];
    for (var i = 0; i < pages.length; i++) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final paint = Paint()..isAntiAlias = true;
      canvas.drawColor(design.background, BlendMode.src);
      canvas.drawRect(const Rect.fromLTWH(0, 0, _cardWidth, 10), paint..color = AppColors.gold);
      const face = Rect.fromLTWH(40, 40, 88, 88);
      canvas.save();
      canvas.clipPath(Path()..addOval(face));
      canvas.drawRect(face, paint..color = AppColors.gold);
      if (portrait != null) {
        final side = portrait.width < portrait.height ? portrait.width : portrait.height;
        canvas.drawImageRect(portrait, Rect.fromCenter(
          center: Offset(portrait.width / 2, portrait.height / 2),
          width: side.toDouble(), height: side.toDouble()), face, paint);
      }
      canvas.restore();

      void label(String text, double x, double y, double maxWidth, double size,
          {bool bold = false, int? maxLines = 1, Color? color}) {
        final painter = _painter(text, TextStyle(color: color ?? design.foreground,
          fontSize: size, height: 1.32, fontWeight: bold ? FontWeight.bold : FontWeight.normal),
          maxLines: maxLines)..layout(maxWidth: maxWidth);
        painter.paint(canvas, Offset(x, y));
        painter.dispose();
      }

      if (portrait == null) label(name.characters.first, 71, 63, 55, 32,
        bold: true, color: AppColors.textPrimary);
      label(name, 153, 52, 510, 33, bold: true);
      label(username, 153, 97, 510, 24);
      label(pages[i], 60, 179, _textWidth, _bodyStyle.fontSize!, maxLines: null);
      canvas.drawRect(const Rect.fromLTWH(60, 765, 600, 2), paint..color = AppColors.gold);
      const mark = Rect.fromLTWH(60, 791, 55, 55);
      canvas.drawImageRect(logo, Rect.fromLTWH(0, 0, logo.width.toDouble(), logo.height.toDouble()), mark, paint);
      label(EchoWords.cardAttribution, 132, 793, 480, 24, bold: true);
      if (includeDate) label(dateLabel(source['created_at']), 132, 830, 450, 19);
      if (pages.length > 1) label('${i + 1} / ${pages.length}', 589, 827, 99, 19, bold: true);
      final picture = recorder.endRecording();
      try {
        final image = await picture.toImage(_cardWidth.toInt(), _cardHeight.toInt());
        try {
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          results.add(png!.buffer.asUint8List());
        } finally { image.dispose(); }
      } finally { picture.dispose(); }
    }
    return results;
  } finally {
    logo.dispose();
    portrait?.dispose();
  }
}

class EchoCardPage extends StatefulWidget {
  const EchoCardPage({super.key, required this.api, required this.id, required this.link, required this.openOriginal});
  final SankofaApi api;
  final String id, link;
  final Future<void> Function(BuildContext) openOriginal;
  @override
  State<EchoCardPage> createState() => _CardState();
}

class _CardState extends State<EchoCardPage> {
  EchoCardDesign design = EchoCardDesign.cream;
  bool date = true, busy = false;
  int index = 0;
  final pager = PageController();
  late Future<List<Uint8List>> preview = load();
  String get path => 'social/posts/${widget.id}/card/';

  Future<List<Uint8List>> load() async {
    final currentDesign = design;
    final currentDate = date;
    final source = obj(await widget.api.request(path));
    final url = obj(source['creator'])['avatar_url'];
    Uint8List? avatar;
    if (url is String) {
      try { avatar = await widget.api.download(url); } catch (_) {}
    }
    return renderEchoCards(source, currentDesign, includeDate: currentDate, avatar: avatar);
  }

  void refresh() {
    if (pager.hasClients) pager.jumpToPage(0);
    setState(() { index = 0; preview = load(); });
  }

  Future<void> action(String name) async {
    setState(() => busy = true);
    await attempt(context, () async {
      if (name == 'text' || name == 'link') {
        final source = obj(await widget.api.request(path));
        await Clipboard.setData(ClipboardData(text: name == 'text' ? source['body'] as String : widget.link));
        if (mounted) notice(context, name == 'text' ? 'Original text copied.' : 'Echo link copied.');
        return;
      }
      final current = index;
      final cards = await load();
      if (!mounted) return;
      String filename(int i) => 'echo-${widget.id}-card-${i + 1}.png';
      if (name == 'share') {
        final box = context.findRenderObject() as RenderBox?;
        await Share.shareXFiles([
          for (var i = 0; i < cards.length; i++) XFile.fromData(cards[i], name: filename(i), mimeType: 'image/png'),
        ], fileNameOverrides: List.generate(cards.length, filename),
          sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size);
      } else {
        final page = current.clamp(0, cards.length - 1).toInt();
        await saveMedia(cards[page], filename(page), 'image/png');
      }
    });
    if (mounted) setState(() => busy = false);
  }

  @override
  void dispose() { pager.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => Frame(
    title: 'Preview Echo Card',
    child: Column(children: [
      Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: DropdownButtonFormField<EchoCardDesign>(
        value: design,
        decoration: const InputDecoration(labelText: 'Select Card Design'),
        items: [for (final design in EchoCardDesign.values) DropdownMenuItem(value: design, child: Text(design.label))],
        onChanged: busy ? null : (value) { if (value != null) { design = value; refresh(); } },
      )),
      SwitchListTile(value: date, title: const Text('Include original publication date'),
        onChanged: busy ? null : (value) { date = value; refresh(); }),
      if (busy) const LinearProgressIndicator(),
      Expanded(child: FutureBuilder<List<Uint8List>>(
        future: preview,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator.adaptive());
          }
          final cards = snapshot.data;
          if (cards == null || cards.isEmpty) {
            return Center(child: TextButton(onPressed: refresh, child: const Text('Echo Card unavailable · Retry')));
          }
          return Column(children: [
            Expanded(child: PageView.builder(controller: pager, itemCount: cards.length,
              onPageChanged: (value) => setState(() => index = value),
              itemBuilder: (_, page) => Image.memory(cards[page], fit: BoxFit.contain))),
            if (cards.length > 1) Text('Card ${index + 1} of ${cards.length} · Swipe to see all cards'),
            Wrap(alignment: WrapAlignment.center, children: [
              TextButton(onPressed: busy ? null : () => action('download'), child: const Text('Download Echo Card')),
              TextButton(onPressed: busy ? null : () => action('share'), child: const Text('Share Echo Card')),
              TextButton(onPressed: busy ? null : () => action('text'), child: const Text('Copy Original Text')),
              TextButton(onPressed: busy ? null : () => action('link'), child: const Text(EchoWords.copyEchoLink)),
              TextButton(onPressed: busy ? null : () => widget.openOriginal(context), child: const Text(EchoWords.viewOriginal)),
            ]),
          ]);
        },
      )),
    ]),
  );
}
