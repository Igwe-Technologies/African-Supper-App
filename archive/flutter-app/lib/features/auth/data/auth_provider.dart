import 'package:flutter/foundation.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/token_storage.dart';
import '../../../shared/models/app_user.dart';
import 'auth_repository.dart';

/// High-level app-wide auth state, exposed via [Provider]/[ChangeNotifier]
/// so any widget (auth gate in main.dart, ProfileTab, auth screens) can
/// read the current session and react to changes.
enum AuthStatus {
  /// Still checking secure storage for a persisted session at app start.
  unknown,

  /// No valid session - show the welcome/login flow.
  unauthenticated,

  /// A valid access token is loaded and `/auth/me/` succeeded.
  authenticated,
}

class AuthProvider extends ChangeNotifier {
  AuthProvider({
    required ApiClient apiClient,
    AuthRepository? repository,
    TokenStorage? tokenStorage,
  }) : _apiClient = apiClient,
       _repository = repository ?? AuthRepository(apiClient),
       _tokenStorage = tokenStorage ?? TokenStorage() {
    _apiClient.setTokenRefresher(_refreshAccessToken);
    _apiClient.setUnauthorizedHandler(_forceLogout);
  }

  final ApiClient _apiClient;
  final AuthRepository _repository;
  final TokenStorage _tokenStorage;

  AuthStatus _status = AuthStatus.unknown;
  AppUser? _user;
  String? _refreshToken;
  String? _lastError;
  bool _busy = false;

  AuthStatus get status => _status;
  AppUser? get user => _user;
  String? get lastError => _lastError;
  bool get busy => _busy;
  bool get isAuthenticated => _status == AuthStatus.authenticated;

  AuthRepository get repository => _repository;

  /// Reads (or generates) this install's stable device identifier -
  /// screens need this for the OTP-verify/login calls that establish a
  /// new session.
  Future<String> get deviceId => _tokenStorage.readOrCreateDeviceId();

  /// Call once at app start (before `runApp`'s widget tree needs it, or
  /// via a splash screen's `initState`) to restore a persisted session.
  Future<void> bootstrap() async {
    final access = await _tokenStorage.readAccessToken();
    final refresh = await _tokenStorage.readRefreshToken();
    if (access == null || refresh == null) {
      _status = AuthStatus.unauthenticated;
      notifyListeners();
      return;
    }

    _refreshToken = refresh;
    _apiClient.setAccessToken(access);
    try {
      _user = await _repository.me();
      _status = AuthStatus.authenticated;
    } catch (_) {
      // Access token expired/invalid - try one refresh before giving up.
      final refreshed = await _refreshAccessToken();
      if (refreshed != null) {
        try {
          _user = await _repository.me();
          _status = AuthStatus.authenticated;
        } catch (_) {
          await _clearSession();
        }
      } else {
        await _clearSession();
      }
    }
    notifyListeners();
  }

  /// Public entry point for flows whose repository call is made directly
  /// by a screen (e.g. account reactivation, which doesn't have a
  /// dedicated AuthProvider wrapper method) but still needs the
  /// resulting [AuthSession] persisted and [AuthStatus] updated the same
  /// way every other login path is.
  Future<void> adoptSession(AuthSession session) => _persistSession(session);

  Future<void> _persistSession(AuthSession session) async {
    await _tokenStorage.saveTokens(
      access: session.access,
      refresh: session.refresh,
    );
    _apiClient.setAccessToken(session.access);
    _refreshToken = session.refresh;
    _user = session.user;
    _status = AuthStatus.authenticated;
  }

  Future<T> _runBusy<T>(Future<T> Function() action) async {
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      final result = await action();
      return result;
    } on ApiException catch (e) {
      _lastError = e.message;
      rethrow;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------
  // Registration
  // ---------------------------------------------------------------------
  Future<String> registerRequest({
    required String phoneNumber,
    String? email,
    String? password,
  }) {
    return _runBusy(
      () => _repository.registerRequest(
        phoneNumber: phoneNumber,
        email: email,
        password: password,
      ),
    );
  }

  Future<void> registerVerify({
    required String phoneNumber,
    required String code,
    String? email,
    String? password,
  }) {
    return _runBusy(() async {
      final deviceIdValue = await deviceId;
      final session = await _repository.registerVerify(
        phoneNumber: phoneNumber,
        code: code,
        deviceId: deviceIdValue,
        email: email,
        password: password,
      );
      await _persistSession(session);
    });
  }

  // ---------------------------------------------------------------------
  // OTP login (phone)
  // ---------------------------------------------------------------------
  Future<void> otpLoginRequest({required String phoneNumber}) {
    return _runBusy(
      () => _repository.otpLoginRequest(phoneNumber: phoneNumber),
    );
  }

  Future<void> otpLoginVerify({
    required String phoneNumber,
    required String code,
  }) {
    return _runBusy(() async {
      final deviceIdValue = await deviceId;
      final session = await _repository.otpLoginVerify(
        phoneNumber: phoneNumber,
        code: code,
        deviceId: deviceIdValue,
      );
      await _persistSession(session);
    });
  }

  // ---------------------------------------------------------------------
  // Password login (phone)
  // ---------------------------------------------------------------------
  Future<void> passwordLogin({
    required String phoneNumber,
    required String password,
  }) {
    return _runBusy(() async {
      final deviceIdValue = await deviceId;
      final session = await _repository.passwordLogin(
        phoneNumber: phoneNumber,
        password: password,
        deviceId: deviceIdValue,
      );
      await _persistSession(session);
    });
  }

  // ---------------------------------------------------------------------
  // Email authentication
  // ---------------------------------------------------------------------
  Future<void> emailOtpLoginRequest({required String email}) {
    return _runBusy(() => _repository.emailOtpLoginRequest(email: email));
  }

  Future<void> emailOtpLoginVerify({
    required String email,
    required String code,
  }) {
    return _runBusy(() async {
      final deviceIdValue = await deviceId;
      final session = await _repository.emailOtpLoginVerify(
        email: email,
        code: code,
        deviceId: deviceIdValue,
      );
      await _persistSession(session);
    });
  }

  Future<void> emailPasswordLogin({
    required String email,
    required String password,
  }) {
    return _runBusy(() async {
      final deviceIdValue = await deviceId;
      final session = await _repository.emailPasswordLogin(
        email: email,
        password: password,
        deviceId: deviceIdValue,
      );
      await _persistSession(session);
    });
  }

  Future<void> emailVerifyRequest({required String email}) {
    return _runBusy(() => _repository.emailVerifyRequest(email: email));
  }

  Future<void> emailVerifyConfirm({
    required String email,
    required String code,
  }) {
    return _runBusy(() async {
      _user = await _repository.emailVerifyConfirm(email: email, code: code);
      notifyListeners();
    });
  }

  // ---------------------------------------------------------------------
  // Password reset (forgot password)
  // ---------------------------------------------------------------------
  Future<void> passwordResetRequest({required String phoneNumber}) {
    return _runBusy(
      () => _repository.passwordResetRequest(phoneNumber: phoneNumber),
    );
  }

  Future<void> passwordResetConfirm({
    required String phoneNumber,
    required String code,
    required String newPassword,
  }) {
    return _runBusy(
      () => _repository.passwordResetConfirm(
        phoneNumber: phoneNumber,
        code: code,
        newPassword: newPassword,
      ),
    );
  }

  Future<void> passwordChange({
    required String currentPassword,
    required String newPassword,
  }) {
    return _runBusy(
      () => _repository.passwordChange(
        currentPassword: currentPassword,
        newPassword: newPassword,
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Session / logout / deactivation
  // ---------------------------------------------------------------------
  Future<void> logout() async {
    await _runBusy(() async {
      if (_refreshToken != null) {
        try {
          await _repository.logout(refresh: _refreshToken!);
        } catch (_) {
          // Best-effort: even if the network call fails, clear local
          // session so the user isn't stuck "logged in" on this device.
        }
      }
      await _clearSession();
    });
  }

  Future<void> deactivateAccount({required String password}) {
    return _runBusy(() async {
      await _repository.deactivateAccount(password: password);
      await _clearSession();
    });
  }

  Future<void> refreshCurrentUser() {
    return _runBusy(() async {
      _user = await _repository.me();
      notifyListeners();
    });
  }

  Future<void> _clearSession() async {
    await _tokenStorage.clearTokens();
    _apiClient.setAccessToken(null);
    _refreshToken = null;
    _user = null;
    _status = AuthStatus.unauthenticated;
    notifyListeners();
  }

  void _forceLogout() {
    // Fire-and-forget: called synchronously from ApiClient's 401 handler.
    unawaited(_clearSession());
  }

  Future<String?> _refreshAccessToken() async {
    if (_refreshToken == null) return null;
    try {
      final tokens = await _repository.tokenRefresh(refresh: _refreshToken!);
      _refreshToken = tokens['refresh'];
      final access = tokens['access']!;
      await _tokenStorage.saveTokens(access: access, refresh: _refreshToken!);
      return access;
    } catch (_) {
      return null;
    }
  }
}

void unawaited(Future<void> future) {
  // Explicit no-op sink so `_forceLogout` (which must stay synchronous
  // for ApiClient's callback signature) can kick off the async cleanup
  // without the analyzer flagging an unawaited future.
}
