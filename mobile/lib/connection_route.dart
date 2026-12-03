import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Keep storage keys and shared links on the canonical origin. Only the
/// transport changes when one of Echo's two public HTTPS routes is unreachable.
class EchoConnectionRoute {
  static final direct =
      Uri.parse('https://sankofa-connect-api.onrender.com/api/v1/');
  static final website =
      Uri.parse('https://echo-app-guide.lunarguide1.chatgpt.site/api/v1/');
  EchoConnectionRoute(this.client, {this.preferWebsite = false});

  final http.Client client;
  final bool preferWebsite;
  Uri? _selected;
  Future<Uri>? _checking;

  Uri transport(Uri canonical) =>
      canonical.origin == direct.origin && _selected != null
          ? canonical.replace(host: _selected!.host)
          : canonical;

  void failed(Uri address) {
    if (address.host == _selected?.host) _selected = null;
  }

  Future<Uri> select() {
    // The official website has already loaded over this origin. Submit through
    // its fixed Django relay without waiting for a separate readiness probe.
    if (preferWebsite) return Future.value(_selected = website);
    return _selected != null
        ? Future.value(_selected)
        : _checking ??= _check().whenComplete(() => _checking = null);
  }

  Future<Uri> _check() async {
    final ready = Completer<Uri>();
    var failures = 0;
    Future<void> probe(Uri base) async {
      try {
        // No credentials, cookies or account identifiers are sent by this probe.
        final response = await client.get(base.resolve('health/'), headers: {
          'Accept': 'application/json'
        }).timeout(const Duration(seconds: 45));
        final body = jsonDecode(response.body);
        if (response.statusCode == 200 &&
            body is Map &&
            body['status'] == 'ok' &&
            body['service'] == 'sankofa-connect-backend') {
          if (!ready.isCompleted) ready.complete(base);
          return;
        }
      } catch (_) {
        // The other official route can still succeed.
      }
      if (++failures == 2 && !ready.isCompleted) {
        ready.completeError(TimeoutException('Echo is unreachable'));
      }
    }

    final first = preferWebsite ? website : direct;
    unawaited(probe(first));
    final fallback = Timer(const Duration(seconds: 2), () {
      unawaited(probe(preferWebsite ? direct : website));
    });
    try {
      return _selected = await ready.future;
    } finally {
      fallback.cancel();
    }
  }
}
