import 'package:web_socket_channel/web_socket_channel.dart';

import 'socket_transport_web.dart'
    if (dart.library.io) 'socket_transport_native.dart' as platform;

WebSocketChannel connectEchoSocket(Uri endpoint, String token,
        {required bool allowHeader}) =>
    platform.connectEchoSocket(endpoint, token, allowHeader: allowHeader);
