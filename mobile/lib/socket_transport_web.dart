import 'package:web_socket_channel/web_socket_channel.dart';

WebSocketChannel connectEchoSocket(Uri endpoint, String token,
        {required bool allowHeader}) =>
    WebSocketChannel.connect(
        endpoint.replace(queryParameters: {'token': token}));
