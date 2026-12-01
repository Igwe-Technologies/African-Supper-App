import '../../../core/network/api_client.dart';
import '../../../core/network/device_context.dart';
import '../../../shared/models/app_user.dart';
import '../../../shared/models/device_session.dart';

/// Result of any endpoint that issues a fresh session (login/register
/// verify/reactivate verify) - mirrors `_auth_success_payload()` on the
/// backend (apps/authentication/views.py).
class AuthSession {
  const AuthSession({
    required this.user,
    required this.access,
    required this.refresh,
  });

  final AppUser user;
  final String access;
  final String refresh;

  factory AuthSession.fromJson(Map<String, dynamic> json) {
    return AuthSession(
      user: AppUser.fromJson(json['user'] as Map<String, dynamic>),
      access: json['access'] as String,
      refresh: json['refresh'] as String,
    );
  }
}

/// Data layer wrapping every `/auth/*` backend endpoint (apps.
/// authentication.urls). This is the ONLY place in the Flutter app that
/// should know these URL paths - screens/AuthProvider call through here.
///
/// Deliberately does not touch token storage itself: it returns raw
/// [AuthSession]/data and lets AuthProvider decide what to persist,
/// keeping this class easily unit-testable with a fake [ApiClient].
class AuthRepository {
  AuthRepository(this._apiClient);

  final ApiClient _apiClient;

  Map<String, dynamic> _deviceContext(String deviceId, {String? pushToken}) => {
    'device_id': deviceId,
    'device_name': resolveDeviceName(),
    'platform': resolvePlatform(),
    if (pushToken != null && pushToken.isNotEmpty) 'push_token': pushToken,
  };

  // ---------------------------------------------------------------------
  // Registration
  // ---------------------------------------------------------------------
  Future<String> registerRequest({
    required String phoneNumber,
    String? email,
    String? password,
    String? countryId,
  }) async {
    final result = await _apiClient.post(
      'auth/register/',
      authRequired: false,
      body: {
        'phone_number': phoneNumber,
        if (email != null && email.isNotEmpty) 'email': email,
        if (password != null && password.isNotEmpty) 'password': password,
        if (countryId != null && countryId.isNotEmpty) 'country_id': countryId,
      },
    );
    return (result as Map<String, dynamic>)['detail'] as String;
  }

  Future<AuthSession> registerVerify({
    required String phoneNumber,
    required String code,
    required String deviceId,
    String? email,
    String? password,
    String? countryId,
  }) async {
    final result = await _apiClient.post(
      'auth/register/verify/',
      authRequired: false,
      body: {
        'phone_number': phoneNumber,
        'code': code,
        if (email != null && email.isNotEmpty) 'email': email,
        if (password != null && password.isNotEmpty) 'password': password,
        if (countryId != null && countryId.isNotEmpty) 'country_id': countryId,
        ..._deviceContext(deviceId),
      },
    );
    return AuthSession.fromJson(result as Map<String, dynamic>);
  }

  // ---------------------------------------------------------------------
  // OTP login (phone)
  // ---------------------------------------------------------------------
  Future<void> otpLoginRequest({required String phoneNumber}) async {
    await _apiClient.post(
      'auth/otp/request/',
      authRequired: false,
      body: {'phone_number': phoneNumber},
    );
  }

  Future<AuthSession> otpLoginVerify({
    required String phoneNumber,
    required String code,
    required String deviceId,
  }) async {
    final result = await _apiClient.post(
      'auth/otp/verify/',
      authRequired: false,
      body: {
        'phone_number': phoneNumber,
        'code': code,
        ..._deviceContext(deviceId),
      },
    );
    return AuthSession.fromJson(result as Map<String, dynamic>);
  }

  // ---------------------------------------------------------------------
  // Password login (phone)
  // ---------------------------------------------------------------------
  Future<AuthSession> passwordLogin({
    required String phoneNumber,
    required String password,
    required String deviceId,
  }) async {
    final result = await _apiClient.post(
      'auth/login/',
      authRequired: false,
      body: {
        'phone_number': phoneNumber,
        'password': password,
        ..._deviceContext(deviceId),
      },
    );
    return AuthSession.fromJson(result as Map<String, dynamic>);
  }

  // ---------------------------------------------------------------------
  // Email authentication
  // ---------------------------------------------------------------------
  Future<void> emailOtpLoginRequest({required String email}) async {
    await _apiClient.post(
      'auth/email/otp/request/',
      authRequired: false,
      body: {'email': email},
    );
  }

  Future<AuthSession> emailOtpLoginVerify({
    required String email,
    required String code,
    required String deviceId,
  }) async {
    final result = await _apiClient.post(
      'auth/email/otp/verify/',
      authRequired: false,
      body: {'email': email, 'code': code, ..._deviceContext(deviceId)},
    );
    return AuthSession.fromJson(result as Map<String, dynamic>);
  }

  Future<AuthSession> emailPasswordLogin({
    required String email,
    required String password,
    required String deviceId,
  }) async {
    final result = await _apiClient.post(
      'auth/email/login/',
      authRequired: false,
      body: {'email': email, 'password': password, ..._deviceContext(deviceId)},
    );
    return AuthSession.fromJson(result as Map<String, dynamic>);
  }

  Future<void> emailVerifyRequest({required String email}) async {
    await _apiClient.post('auth/email/verify/request/', body: {'email': email});
  }

  Future<AppUser> emailVerifyConfirm({
    required String email,
    required String code,
  }) async {
    final result = await _apiClient.post(
      'auth/email/verify/confirm/',
      body: {'email': email, 'code': code},
    );
    return AppUser.fromJson(result as Map<String, dynamic>);
  }

  // ---------------------------------------------------------------------
  // Token lifecycle
  // ---------------------------------------------------------------------
  Future<Map<String, String>> tokenRefresh({required String refresh}) async {
    final result = await _apiClient.post(
      'auth/token/refresh/',
      authRequired: false,
      body: {'refresh': refresh},
    );
    final data = result as Map<String, dynamic>;
    return {
      'access': data['access'] as String,
      'refresh': data['refresh'] as String,
    };
  }

  Future<void> logout({required String refresh}) async {
    await _apiClient.post('auth/logout/', body: {'refresh': refresh});
  }

  // ---------------------------------------------------------------------
  // Password reset (forgot password)
  // ---------------------------------------------------------------------
  Future<void> passwordResetRequest({required String phoneNumber}) async {
    await _apiClient.post(
      'auth/password/reset/request/',
      authRequired: false,
      body: {'phone_number': phoneNumber},
    );
  }

  Future<void> passwordResetConfirm({
    required String phoneNumber,
    required String code,
    required String newPassword,
  }) async {
    await _apiClient.post(
      'auth/password/reset/confirm/',
      authRequired: false,
      body: {
        'phone_number': phoneNumber,
        'code': code,
        'new_password': newPassword,
      },
    );
  }

  Future<void> passwordChange({
    required String currentPassword,
    required String newPassword,
  }) async {
    await _apiClient.post(
      'auth/password/change/',
      body: {'current_password': currentPassword, 'new_password': newPassword},
    );
  }

  // ---------------------------------------------------------------------
  // Current user
  // ---------------------------------------------------------------------
  Future<AppUser> me() async {
    final result = await _apiClient.get('auth/me/');
    return AppUser.fromJson(result as Map<String, dynamic>);
  }

  // ---------------------------------------------------------------------
  // Device / session management
  // ---------------------------------------------------------------------
  Future<List<DeviceSession>> listDevices({String? currentDeviceId}) async {
    final result = await _apiClient.get(
      'auth/devices/',
      query: currentDeviceId != null ? {'device_id': currentDeviceId} : null,
    );
    return (result as List)
        .map((e) => DeviceSession.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> revokeDevice({required String deviceId}) async {
    await _apiClient.delete('auth/devices/$deviceId/');
  }

  // ---------------------------------------------------------------------
  // Account activation/deactivation
  // ---------------------------------------------------------------------
  Future<void> deactivateAccount({required String password}) async {
    await _apiClient.post(
      'auth/account/deactivate/',
      body: {'password': password},
    );
  }

  Future<void> reactivateRequest({required String phoneNumber}) async {
    await _apiClient.post(
      'auth/account/reactivate/request/',
      authRequired: false,
      body: {'phone_number': phoneNumber},
    );
  }

  Future<AuthSession> reactivateConfirm({
    required String phoneNumber,
    required String code,
    required String deviceId,
  }) async {
    final result = await _apiClient.post(
      'auth/account/reactivate/confirm/',
      authRequired: false,
      body: {
        'phone_number': phoneNumber,
        'code': code,
        ..._deviceContext(deviceId),
      },
    );
    return AuthSession.fromJson(result as Map<String, dynamic>);
  }
}
