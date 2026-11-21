// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:async';
import 'dart:html' as html;
import 'dart:typed_data';

Future<bool> saveVideo(Uint8List bytes, String filename) async {
  final url =
      html.Url.createObjectUrlFromBlob(html.Blob([bytes], 'video/mp4'));
  final link = html.AnchorElement(href: url)..download = filename;
  html.document.body?.append(link);
  link.click();
  link.remove();
  Timer(const Duration(seconds: 10), () => html.Url.revokeObjectUrl(url));
  return true;
}
