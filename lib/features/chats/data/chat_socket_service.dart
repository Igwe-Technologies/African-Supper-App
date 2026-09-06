import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../../core/config/app_config.dart';

/// A single decoded server->client event from `ws/messaging/`, e.g.
/// `{"type": "chat.message", "payload": {...}}` - mirrors the event
/// shapes documented in the backend's consumers.py.
class ChatSocketEvent {
  const ChatSocketEvent({required this.type, required this.payload});

  final String type;
  final Map<String, dynamic> payload;

  factory ChatSocketEvent.fromJson(Map<String, dynamic> json) {
    return ChatSocketEvent(
      type: json['type']?.toString() ?? '',
      payload: (json['payload'] as Map<String, dynamic>?) ?? const {},
    );
  }
}

/// Thin wrapper around a single WebSocket connection to
/// `ws/messaging/` (see apps.messaging.consumers.MessagingConsumer on
/// the backend - **one socket per authenticated user**, not one per
/// conversation; join/leave individual conversations dynamically).
///
/// Owns reconnection: if the socket drops (network blip, backend
/// restart), it retries with a short backoff rather than leaving the
/// UI silently stuck in "not connected" - this class is exactly the
/// kind of code whose absence previously looked, to a user, like "the
/// backend isn't connecting" even when the backend itself was healthy.
class ChatSocketService {
  ChatSocketService({
    required String Function() accessTokenProvider,
    bool enabled = true,
  }) : _accessTokenProvider = accessTokenProvider,
       _enabled = enabled;

  final String Function() _accessTokenProvider;

  /// Test-only seam: when `false`, [connect] is a no-op and never opens a
  /// real [WebSocketChannel] or schedules a reconnect [Timer]. Widget
  /// tests that only need `ChatsProvider`/`ChatsTab` to exist (without a
  /// real backend socket to connect to) construct a disabled service via
  /// `ChatSocketService(accessTokenProvider: ..., enabled: false)` so
  /// `pumpAndSettle()` never sees a pending timer or network error.
  final bool _enabled;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _reconnectTimer;
  bool _disposed = false;
  bool _connecting = false;
  int _retryAttempt = 0;

  final Set<String> _joinedConversations = {};
  final StreamController<ChatSocketEvent> _events =
      StreamController<ChatSocketEvent>.broadcast();
  final StreamController<bool> _connectionState =
      StreamController<bool>.broadcast();

  /// Broadcast stream of every decoded server event
  /// (`chat.message`/`chat.typing`/`chat.presence`/etc). Widgets should
  /// filter by [ChatSocketEvent.type] and/or `payload['conversation_id']`.
  Stream<ChatSocketEvent> get events => _events.stream;

  /// Emits `true` once the socket is open, `false` on disconnect - lets
  /// the UI show a subtle "reconnecting..." indicator instead of
  /// silently failing sends.
  Stream<bool> get connectionState => _connectionState.stream;

  bool get isConnected => _channel != null && !_connecting;

  void connect() {
    if (!_enabled || _disposed || _connecting || _channel != null) return;
    _connecting = true;
    try {
      final token = _accessTokenProvider();
      final uri = Uri.parse(AppConfig.wsMessagingUrl(token));
      final channel = WebSocketChannel.connect(uri);
      _channel = channel;
      _subscription = channel.stream.listen(
        _onData,
        onError: (_) => _handleDisconnect(),
        onDone: _handleDisconnect,
        cancelOnError: true,
      );
      _connecting = false;
      _retryAttempt = 0;
      _connectionState.add(true);
      // Re-join whatever conversations the UI had joined before a
      // reconnect (e.g. the currently-open chat screen).
      for (final conversationId in _joinedConversations) {
        _send({
          'action': 'join_conversation',
          'conversation_id': conversationId,
        });
      }
    } catch (e) {
      if (kDebugMode) debugPrint('ChatSocketService connect error: $e');
      _connecting = false;
      _scheduleReconnect();
    }
  }

  void _onData(dynamic raw) {
    try {
      final decoded = jsonDecode(raw as String) as Map<String, dynamic>;
      _events.add(ChatSocketEvent.fromJson(decoded));
    } catch (e) {
      if (kDebugMode) debugPrint('ChatSocketService decode error: $e');
    }
  }

  void _handleDisconnect() {
    _subscription?.cancel();
    _subscription = null;
    _channel = null;
    _connecting = false;
    _connectionState.add(false);
    if (!_disposed) _scheduleReconnect();
  }

  void _scheduleReconnect() {
    _reconnectTimer?.cancel();
    _retryAttempt = (_retryAttempt + 1).clamp(1, 6);
    final delaySeconds = _retryAttempt * 2; // 2s, 4s, ... capped at 12s
    _reconnectTimer = Timer(Duration(seconds: delaySeconds), connect);
  }

  void _send(Map<String, dynamic> message) {
    final channel = _channel;
    if (channel == null) return;
    try {
      channel.sink.add(jsonEncode(message));
    } catch (e) {
      if (kDebugMode) debugPrint('ChatSocketService send error: $e');
    }
  }

  void joinConversation(String conversationId) {
    _joinedConversations.add(conversationId);
    _send({'action': 'join_conversation', 'conversation_id': conversationId});
  }

  void leaveConversation(String conversationId) {
    _joinedConversations.remove(conversationId);
    _send({'action': 'leave_conversation', 'conversation_id': conversationId});
  }

  void sendTyping({required String conversationId, required bool isTyping}) {
    _send({
      'action': 'typing',
      'conversation_id': conversationId,
      'is_typing': isTyping,
    });
  }

  /// Optimistic real-time send over the socket. The REST endpoint
  /// remains the source of truth/fallback for sending (used by
  /// [ChatRepository.sendText]) - callers typically prefer REST for
  /// guaranteed delivery confirmation and only use this for the
  /// "instant" feel when the socket is already known to be connected.
  void sendMessage({
    required String conversationId,
    required String body,
    String? replyTo,
  }) {
    _send({
      'action': 'send_message',
      'conversation_id': conversationId,
      'body': body,
      if (replyTo != null) 'reply_to': replyTo,
    });
  }

  void markRead({
    required String conversationId,
    required List<String> messageIds,
  }) {
    _send({
      'action': 'mark_read',
      'conversation_id': conversationId,
      'message_ids': messageIds,
    });
  }

  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _subscription?.cancel();
    _channel?.sink.close();
    _events.close();
    _connectionState.close();
  }
}
