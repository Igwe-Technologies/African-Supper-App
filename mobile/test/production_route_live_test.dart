// Opt-in only. Use the real client transport and disposable production identity.
import 'dart:async';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/connection_route.dart';
import 'package:uuid/uuid.dart';

class ImpairedTransport extends http.BaseClient {
  final live = http.Client();
  int submitted = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.host == EchoConnectionRoute.direct.host) {
      if (request.method != 'GET')
        throw StateError('Unexpected write on the blocked route');
      await Future<void>.delayed(const Duration(seconds: 4));
      throw http.ClientException('connection timed out', request.url);
    }
    if (request.url.origin != EchoConnectionRoute.website.origin)
      throw StateError('Unexpected host');
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (request.method == 'POST') submitted++;
    final response = await live.send(request);
    return http.StreamedResponse(response.stream.asyncMap((chunk) async {
      await Future<void>.delayed(Duration(microseconds: chunk.length * 125));
      return chunk;
    }), response.statusCode, headers: response.headers);
  }

  @override
  void close() => live.close();
}

void main() {
  test(
      'real account works over the website with the direct Render route interrupted',
      () async {
    final transport = ImpairedTransport();
    final api = SankofaApi(
        baseUrl: EchoConnectionRoute.direct.toString(), client: transport);
    final id = const Uuid().v4();
    final password = 'Qa9!' +
        List.generate(32, (_) => Random.secure().nextInt(16).toRadixString(16))
            .join();
    final identity = {
      'email': 'echo-connect-$id@example.com',
      'password': password
    };
    try {
      await api.authenticate(
          'auth/email/register/', {...identity, 'request_id': id},
          newAccount: true);
      final owner = api.userId;
      expect(owner, isNotEmpty);
      expect(transport.submitted, 1);
      await api.authenticate('auth/email/login/', identity);
      expect(api.userId, owner);
      expect(transport.submitted, 2);
      final profile = obj(await api.request('auth/me/'));
      expect(profile['id'], owner);
    } finally {
      if (api.signedIn)
        await api.request('auth/account/deactivate/',
            method: 'POST', data: {'password': password});
      api.dispose();
    }
  },
      skip: !const bool.fromEnvironment('ECHO_LIVE_TEST'),
      timeout: const Timeout(Duration(minutes: 3)));
}
