/// Public-facing user record, mirroring the backend's
/// `UserPublicSerializer` (apps/authentication/serializers.py).
///
/// Deliberately has NO password field - the backend never sends one,
/// and this model should never be extended to carry one either (see
/// /docs/security.md "never expose passwords").
class AppUser {
  const AppUser({
    required this.id,
    required this.phoneNumber,
    this.email,
    this.country,
    required this.phoneVerified,
    required this.emailVerified,
    required this.isActive,
    required this.isBusinessAccount,
    this.lastLoginAt,
    this.createdAt,
  });

  final String id;
  final String phoneNumber;
  final String? email;
  final String? country;
  final bool phoneVerified;
  final bool emailVerified;
  final bool isActive;
  final bool isBusinessAccount;
  final DateTime? lastLoginAt;
  final DateTime? createdAt;

  factory AppUser.fromJson(Map<String, dynamic> json) {
    return AppUser(
      id: json['id']?.toString() ?? '',
      phoneNumber: json['phone_number']?.toString() ?? '',
      email: json['email'] as String?,
      country: json['country']?.toString(),
      phoneVerified: json['phone_verified'] as bool? ?? false,
      emailVerified: json['email_verified'] as bool? ?? false,
      isActive: json['is_active'] as bool? ?? true,
      isBusinessAccount: json['is_business_account'] as bool? ?? false,
      lastLoginAt: _parseDate(json['last_login_at']),
      createdAt: _parseDate(json['created_at']),
    );
  }

  static DateTime? _parseDate(dynamic value) {
    if (value == null) return null;
    return DateTime.tryParse(value.toString());
  }

  AppUser copyWith({String? email, bool? emailVerified}) {
    return AppUser(
      id: id,
      phoneNumber: phoneNumber,
      email: email ?? this.email,
      country: country,
      phoneVerified: phoneVerified,
      emailVerified: emailVerified ?? this.emailVerified,
      isActive: isActive,
      isBusinessAccount: isBusinessAccount,
      lastLoginAt: lastLoginAt,
      createdAt: createdAt,
    );
  }
}
