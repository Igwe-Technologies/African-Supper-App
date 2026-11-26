import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'socket_transport_web.dart' as legacy;

WebSocketChannel connectEchoSocket(Uri endpoint, String token,
    {required bool allowHeader}) {
  if (allowHeader) {
    return IOWebSocketChannel.connect(endpoint,
        headers: {'Authorization': 'Bearer $token'});
  }
  return legacy.connectEchoSocket(endpoint, token, allowHeader: false);
}
