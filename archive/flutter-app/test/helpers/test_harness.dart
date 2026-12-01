import 'package:flutter/material.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'package:flutter_app/core/network/api_client.dart';
import 'package:flutter_app/core/network/token_storage.dart';
import 'package:flutter_app/core/theme/app_theme.dart';
import 'package:flutter_app/features/auth/data/auth_provider.dart';
import 'package:flutter_app/features/chats/data/chat_socket_service.dart';
import 'package:flutter_app/features/chats/data/chats_provider.dart';

// Import the package's own test-only in-memory platform implementation
// (flutter_secure_storage ships this specifically for widget tests) so
// TokenStorage never touches a real platform channel during tests.
// ignore: implementation_imports, depend_on_referenced_packages
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';

/// Installs an in-memory secure-storage backend for the duration of the
/// test file. Call once from `setUp`.
void installFakeSecureStorage() {
  FlutterSecureStoragePlatform.instance = TestFlutterSecureStoragePlatform({});
}

/// Builds an [AuthProvider] wired to a [MockClient] that answers every
/// HTTP call via [handler], plus a real [TokenStorage] backed by the
/// in-memory secure-storage platform installed by
/// [installFakeSecureStorage]. This exercises the full real
/// ApiClient -> AuthRepository -> AuthProvider stack end-to-end without
/// any network access, matching how the app behaves in production.
AuthProvider buildTestAuthProvider({
  required Future<http.Response> Function(http.Request request) handler,
}) {
  final mockClient = MockClient((request) => handler(request));
  final apiClient = ApiClient(client: mockClient);
  return AuthProvider(apiClient: apiClient, tokenStorage: TokenStorage());
}

/// Wraps [child] in the [MaterialApp] + [ChangeNotifierProvider] scaffold
/// every auth screen expects (theme + `context.watch<AuthProvider>()`).
Widget wrapWithAuthProvider({
  required Widget child,
  required AuthProvider authProvider,
}) {
  return ChangeNotifierProvider<AuthProvider>.value(
    value: authProvider,
    child: MaterialApp(theme: AppTheme.light, home: child),
  );
}

/// Builds a [ChatsProvider] wired to a [MockClient] that answers every
/// HTTP call via [handler], with its [ChatSocketService] constructed in
/// `enabled: false` mode - matches [buildTestAuthProvider]'s "exercise
/// the real stack" philosophy for REST (GET /messaging/conversations/
/// etc. really goes through ApiClient -> ChatRepository -> ChatsProvider)
/// while never opening a real WebSocket, since no test backend exists
/// for it to connect to. Without `enabled: false`, `ChatsProvider.start()`
/// would leave a pending reconnect [Timer] behind and `flutter test`
/// would fail with "A Timer is still pending" after the test completes.
ChatsProvider buildTestChatsProvider({
  required Future<http.Response> Function(http.Request request) handler,
}) {
  final mockClient = MockClient((request) => handler(request));
  final apiClient = ApiClient(client: mockClient);
  final socket = ChatSocketService(
    accessTokenProvider: () => apiClient.accessToken ?? '',
    enabled: false,
  );
  return ChatsProvider(apiClient: apiClient, socket: socket);
}

http.Response jsonResponse(Map<String, dynamic> body, {int statusCode = 200}) {
  return http.Response(
    _encode(body),
    statusCode,
    headers: {'content-type': 'application/json'},
  );
}

/// Same as [jsonResponse] but for endpoints that return a bare JSON array
/// at the top level (e.g. `GET /messaging/conversations/` -
/// [ConversationListView] returns `[...]`, not `{"results": [...]}`).
http.Response jsonListResponse(List<dynamic> body, {int statusCode = 200}) {
  final encoded =
      '[${body.map((e) => e is Map<String, dynamic> ? _encode(e) : _encodeValue(e)).join(',')}]';
  return http.Response(
    encoded,
    statusCode,
    headers: {'content-type': 'application/json'},
  );
}

/// A [ChatsProvider] that answers `GET /messaging/conversations/` with an
/// empty list and never touches the network otherwise - the common case
/// for tests that only need `ChatsTab`/`MainShell` to mount without
/// crashing (e.g. `auth_gate_test.dart`), and don't care about actual
/// conversation data.
ChatsProvider buildEmptyTestChatsProvider() {
  return buildTestChatsProvider(
    handler: (request) async => jsonListResponse(const []),
  );
}

String _encode(Map<String, dynamic> body) {
  final buffer = StringBuffer('{');
  var first = true;
  body.forEach((key, value) {
    if (!first) buffer.write(',');
    first = false;
    buffer.write('"$key":');
    buffer.write(_encodeValue(value));
  });
  buffer.write('}');
  return buffer.toString();
}

String _encodeValue(dynamic value) {
  if (value == null) return 'null';
  if (value is String) return '"${value.replaceAll('"', '\\"')}"';
  if (value is bool || value is num) return value.toString();
  if (value is Map<String, dynamic>) return _encode(value);
  if (value is List) return '[${value.map(_encodeValue).join(',')}]';
  return '"$value"';
}

Map<String, dynamic> sampleUserJson({String phoneNumber = '+23276000000'}) {
  return {
    'id': 'a5f0c1e0-0000-4000-8000-000000000000',
    'phone_number': phoneNumber,
    'email': null,
    'country': null,
    'phone_verified': true,
    'email_verified': false,
    'is_active': true,
    'is_business_account': false,
    'last_login_at': null,
    'created_at': '2025-01-01T00:00:00Z',
  };
}

Map<String, dynamic> sampleAuthSessionJson({
  String phoneNumber = '+23276000000',
}) {
  return {
    'user': sampleUserJson(phoneNumber: phoneNumber),
    'access': 'fake-access-token',
    'refresh': 'fake-refresh-token',
  };
}

// ---------------------------------------------------------------------
// Chat feature sample JSON - mirrors the backend's
// `_ParticipantSerializer`/`ConversationSerializer`/`MessageSerializer`/
// `SearchResultSerializer` shapes closely enough for widget tests that
// exercise ChatRepository -> ChatsProvider/ChatThreadController end to
// end via a mocked ApiClient, matching this file's existing philosophy
// for the auth stack.
// ---------------------------------------------------------------------

Map<String, dynamic> sampleParticipantJson({
  String userId = 'user-b',
  String username = 'jane',
  String displayName = 'Jane Doe',
  bool isOnline = false,
}) {
  return {
    'user_id': userId,
    'username': username,
    'display_name': displayName,
    'avatar_url': null,
    'is_online': isOnline,
  };
}

Map<String, dynamic> sampleMessageJson({
  String id = 'msg-1',
  String conversationId = 'conv-1',
  Map<String, dynamic>? sender,
  String messageType = 'text',
  String body = 'Hello there',
  bool isMine = false,
  bool isDeleted = false,
  List<Map<String, dynamic>>? reactions,
  String? forwardedFrom,
  String createdAt = '2025-01-01T12:00:00Z',
}) {
  return {
    'id': id,
    'conversation': conversationId,
    'sender': sender ?? sampleParticipantJson(),
    'message_type': messageType,
    'body': body,
    'attachment': null,
    'reply_to': null,
    'forwarded_from': forwardedFrom,
    'reactions': reactions ?? const [],
    'status': isMine ? 'sent' : null,
    'is_mine': isMine,
    'is_deleted': isDeleted,
    'edited_at': null,
    'created_at': createdAt,
  };
}

Map<String, dynamic> sampleConversationJson({
  String id = 'conv-1',
  Map<String, dynamic>? otherParticipant,
  Map<String, dynamic>? lastMessage,
  int unreadCount = 0,
  String? lastMessageAt = '2025-01-01T12:00:00Z',
}) {
  return {
    'id': id,
    'other_participant': otherParticipant ?? sampleParticipantJson(),
    'last_message': lastMessage,
    'unread_count': unreadCount,
    'last_message_at': lastMessageAt,
    'created_at': '2025-01-01T00:00:00Z',
  };
}

Map<String, dynamic> sampleUserSearchResultJson({
  String userId = 'user-c',
  String username = 'amina',
  String displayName = 'Amina Kamara',
}) {
  return {
    'user_id': userId,
    'username': username,
    'display_name': displayName,
    'avatar_url': null,
  };
}
