"""DRF serializers for the authentication API.

Security notes (see /docs/security.md):
- Passwords are `write_only` everywhere and never echoed back in a
  response (US requirement "never expose passwords").
- OTP codes are validated via the service layer (apps.authentication.
  services), never compared directly in a serializer, so the hashing/
  attempt-counting logic lives in exactly one place.
"""

from django.contrib.auth import get_user_model
from django.contrib.auth.hashers import check_password
from rest_framework import serializers

from apps.country_config.models import Country

from .models import Device, Platform
from .validators import validate_e164_phone, validate_strong_password

User = get_user_model()


# ---------------------------------------------------------------------------
# Shared nested serializers
# ---------------------------------------------------------------------------
class UserPublicSerializer(serializers.ModelSerializer):
    """Safe, public-facing user representation - NEVER includes password
    or password_hash.
    """

    class Meta:
        model = User
        fields = [
            "id",
            "phone_number",
            "email",
            "country",
            "phone_verified",
            "email_verified",
            "is_active",
            "is_business_account",
            "last_login_at",
            "created_at",
        ]
        read_only_fields = fields


def session_user_data(user):
    data = dict(UserPublicSerializer(user).data)
    data["features"] = {
        "echo_search_and_saves": True,
        "socket_auth_header": True,
        "direct_send_replay": True,
        "organizer_filters": True,
    }
    data["capabilities"] = {
        "moderation": user.has_perm("moderation.view_report"),
        "moderation_change": user.has_perm("moderation.change_report"),
        "hide_posts": user.has_perm("social.change_post"),
        "hide_listings": user.has_perm("marketplace.change_listing"),
        "analytics": user.is_staff and user.has_perm("administration.view_community_analytics"),
    }
    return data


# ---------------------------------------------------------------------------
# Registration
# ---------------------------------------------------------------------------
class RegistrationRequestSerializer(serializers.Serializer):
    """US-2.1: start registration with phone number (+ optional email/
    password set at this stage; password is required so the account is
    usable via password login immediately after OTP verification, but
    OTP-only accounts remain supported by leaving it blank and using
    OTP login going forward).
    """

    phone_number = serializers.CharField(validators=[validate_e164_phone])
    email = serializers.EmailField(required=False, allow_blank=True)
    password = serializers.CharField(
        write_only=True,
        required=False,
        allow_blank=True,
        max_length=128,
        validators=[validate_strong_password],
    )
    country_id = serializers.UUIDField(required=False)

    def validate_phone_number(self, value):
        if User.objects.filter(phone_number=value, phone_verified=True).exists():
            raise serializers.ValidationError(
                "This phone number is already registered. Please log in instead."
            )
        return value

    def validate_email(self, value):
        if value and User.objects.filter(email=value, email_verified=True).exists():
            raise serializers.ValidationError("This email is already registered.")
        return value

    def validate_country_id(self, value):
        if value and not Country.objects.filter(id=value, is_active=True).exists():
            raise serializers.ValidationError("Unknown or inactive country.")
        return value


class DeviceContextSerializer(serializers.Serializer):
    """Shared device fields required on any endpoint that issues tokens
    (register-verify, login) so a `Device` session row is always created
    consistently - see US-2.4.
    """

    device_id = serializers.CharField(max_length=128)
    device_name = serializers.CharField(max_length=100, required=False, allow_blank=True)
    platform = serializers.ChoiceField(choices=Platform.choices)
    push_token = serializers.CharField(max_length=255, required=False, allow_blank=True)


class RegistrationVerifySerializer(DeviceContextSerializer):
    """US-2.2: verify the OTP sent during registration and create the
    account + first device session + JWT pair in one step.
    """

    phone_number = serializers.CharField(validators=[validate_e164_phone])
    code = serializers.CharField(max_length=10)
    email = serializers.EmailField(required=False, allow_blank=True)
    password = serializers.CharField(
        write_only=True,
        required=False,
        allow_blank=True,
        max_length=128,
        validators=[validate_strong_password],
    )
    country_id = serializers.UUIDField(required=False)

    validate_country_id = RegistrationRequestSerializer.validate_country_id
    validate_email = RegistrationRequestSerializer.validate_email


# ---------------------------------------------------------------------------
# OTP request/verify (also reused for OTP-based login)
# ---------------------------------------------------------------------------
class OTPRequestSerializer(serializers.Serializer):
    phone_number = serializers.CharField(validators=[validate_e164_phone])


class OTPLoginVerifySerializer(DeviceContextSerializer):
    """US-2.3 (OTP login variant): verify an OTP issued for an existing,
    already-registered user and issue a session.
    """

    phone_number = serializers.CharField(validators=[validate_e164_phone])
    code = serializers.CharField(max_length=10)


# ---------------------------------------------------------------------------
# Password login
# ---------------------------------------------------------------------------
class PasswordLoginSerializer(DeviceContextSerializer):
    """US-2.3 (password variant)."""

    phone_number = serializers.CharField(validators=[validate_e164_phone])
    password = serializers.CharField(write_only=True)


# ---------------------------------------------------------------------------
# Email authentication (US-2.3 email variant)
# ---------------------------------------------------------------------------
class EmailOTPRequestSerializer(serializers.Serializer):
    """Request an OTP by email - used both for email-based login and for
    verifying a newly-added/changed email address.
    """

    email = serializers.EmailField()


class EmailOTPLoginVerifySerializer(DeviceContextSerializer):
    """Verify an email-delivered login OTP and issue a session."""

    email = serializers.EmailField()
    code = serializers.CharField(max_length=10)


class EmailPasswordLoginSerializer(DeviceContextSerializer):
    """Login with email + password (mirrors PasswordLoginSerializer but
    keyed on email instead of phone number).
    """

    email = serializers.EmailField()
    password = serializers.CharField(write_only=True)


class EmailVerifyConfirmSerializer(serializers.Serializer):
    """Confirm an email-verification OTP for the currently authenticated
    user, marking `email_verified = True` on their account.
    """

    email = serializers.EmailField()
    code = serializers.CharField(max_length=10)


# ---------------------------------------------------------------------------
# Password reset
# ---------------------------------------------------------------------------
class PasswordResetRequestSerializer(serializers.Serializer):
    phone_number = serializers.CharField(validators=[validate_e164_phone])


class PasswordResetConfirmSerializer(serializers.Serializer):
    phone_number = serializers.CharField(validators=[validate_e164_phone])
    code = serializers.CharField(max_length=10)
    new_password = serializers.CharField(
        write_only=True, max_length=128, validators=[validate_strong_password]
    )


class PasswordChangeSerializer(serializers.Serializer):
    """Authenticated in-app password change (different from the
    forgot-password flow above): requires knowing the current password.
    """

    current_password = serializers.CharField(write_only=True)
    new_password = serializers.CharField(
        write_only=True, max_length=128, validators=[validate_strong_password]
    )

    def validate(self, attrs):
        user = self.context["request"].user
        if not check_password(attrs["current_password"], user.password):
            raise serializers.ValidationError({"current_password": "Current password is incorrect."})
        return attrs


# ---------------------------------------------------------------------------
# Token refresh / logout
# ---------------------------------------------------------------------------
class TokenRefreshRequestSerializer(serializers.Serializer):
    refresh = serializers.CharField()
    request_id = serializers.UUIDField(required=False)
    include_user = serializers.BooleanField(required=False, default=False)


class LogoutSerializer(serializers.Serializer):
    refresh = serializers.CharField()


# ---------------------------------------------------------------------------
# Device / session management (US-2.4)
# ---------------------------------------------------------------------------
class DeviceSerializer(serializers.ModelSerializer):
    is_current = serializers.SerializerMethodField()

    class Meta:
        model = Device
        fields = [
            "id",
            "device_id",
            "device_name",
            "platform",
            "last_ip",
            "last_seen_at",
            "is_revoked",
            "created_at",
            "is_current",
        ]
        read_only_fields = fields

    def get_is_current(self, obj):
        current_device_id = self.context.get("current_device_id")
        return bool(current_device_id) and obj.device_id == current_device_id


# ---------------------------------------------------------------------------
# Account activation/deactivation
# ---------------------------------------------------------------------------
class AccountDeactivateSerializer(serializers.Serializer):
    """Requires the current password as a confirmation step before
    deactivating - prevents a stolen access token alone from disabling
    an account permanently.
    """

    password = serializers.CharField(write_only=True)

    def validate_password(self, value):
        user = self.context["request"].user
        if not check_password(value, user.password):
            raise serializers.ValidationError("Incorrect password.")
        return value


class EmailRegistrationSerializer(DeviceContextSerializer):
    request_id = serializers.UUIDField(required=False)
    email = serializers.EmailField()
    password = serializers.CharField(write_only=True, validators=[validate_strong_password], max_length=128)
    display_name = serializers.CharField(max_length=80, required=False, allow_blank=True)

    def validate_email(self, value):
        return value.strip().lower()
