"""Authentication domain models: OTP codes and device/session tracking.

Design notes (see /docs/database.md §"users / authentication" and
/docs/security.md §1):

- OTP codes are **never stored in plaintext** - only a salted hash
  (Django's password hasher, reused via `make_password`/`check_password`)
  so a database leak doesn't expose active codes.
- `Device` is the session model referenced throughout security.md/user
  flows: one row per logged-in device/client, holding the JTI of its
  current refresh token so a single device's session can be revoked
  (blacklisting that JTI) without affecting a user's other sessions.
"""

import uuid

from django.conf import settings
from django.contrib.auth.hashers import check_password, make_password
from django.db import models
from django.utils import timezone

from apps.core.models import TimeStampedModel


class OTPPurpose(models.TextChoices):
    REGISTRATION = "registration", "Registration"
    LOGIN = "login", "Login"
    PASSWORD_RESET = "password_reset", "Password Reset"
    REACTIVATION = "reactivation", "Account Reactivation"
    EMAIL_LOGIN = "email_login", "Email Login"
    EMAIL_VERIFICATION = "email_verification", "Email Verification"
    ACCOUNT_DELETION = "account_deletion", "Account Deletion"


class OTPChannel(models.TextChoices):
    SMS = "sms", "SMS"
    EMAIL = "email", "Email"


class OTPCode(TimeStampedModel):
    """A one-time verification code issued for registration, login, or
    password reset, delivered via SMS (phone) or email.

    `user` is nullable because registration OTPs are issued *before* an
    account exists (pre-registration verification) - see US-2.1/US-2.2.
    """

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="otp_codes",
        null=True,
        blank=True,
    )
    # Destination is stored redundantly (even when `user` is set) so a
    # lookup never depends on the user record already existing.
    phone_number = models.CharField(max_length=20, blank=True, default="")
    email = models.EmailField(blank=True, default="")
    channel = models.CharField(max_length=10, choices=OTPChannel.choices)

    purpose = models.CharField(max_length=20, choices=OTPPurpose.choices)

    # Never store the raw code - only its hash (see module docstring).
    code_hash = models.CharField(max_length=128)

    expires_at = models.DateTimeField()
    attempts = models.PositiveSmallIntegerField(default=0)
    is_used = models.BooleanField(default=False)

    class Meta:
        indexes = [
            models.Index(fields=["phone_number", "purpose", "is_used"]),
            models.Index(fields=["email", "purpose", "is_used"]),
        ]
        ordering = ["-created_at"]

    def set_code(self, raw_code: str) -> None:
        self.code_hash = make_password(raw_code)

    def check_code(self, raw_code: str) -> bool:
        return check_password(raw_code, self.code_hash)

    @property
    def is_expired(self) -> bool:
        return timezone.now() >= self.expires_at

    @property
    def attempts_remaining(self) -> int:
        from django.conf import settings as dj_settings

        return max(0, dj_settings.OTP_MAX_ATTEMPTS - self.attempts)

    def __str__(self):
        target = self.phone_number or self.email
        return f"OTP({self.purpose}, {target}, used={self.is_used})"


class Platform(models.TextChoices):
    ANDROID = "android", "Android"
    IOS = "ios", "iOS"
    WEB = "web", "Web"


class Device(TimeStampedModel):
    """One row per authenticated client session (US-2.4).

    `refresh_token_jti` holds the JTI of the *currently active* refresh
    token for this device; when the client rotates its refresh token
    (SimpleJWT ROTATE_REFRESH_TOKENS) the JTI on this row is updated so
    "revoke this device" always blacklists the token that's actually in
    use, not a stale one.
    """

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="devices",
    )
    # Client-generated stable identifier for the physical device/install,
    # so the same physical device reconnecting updates the same row
    # instead of accumulating duplicate Device rows per login.
    device_id = models.CharField(max_length=128)
    device_name = models.CharField(max_length=100, blank=True, default="")
    platform = models.CharField(max_length=10, choices=Platform.choices)
    push_token = models.CharField(max_length=255, blank=True, default="")

    session_key = models.CharField(max_length=64, blank=True, default="")
    refresh_token_jti = models.CharField(max_length=64, blank=True, default="")
    # Only the most recent rotation can be retried. Store claims and hashes,
    # never the previous bearer credential or the client's retry secret.
    refresh_retry_token_hash = models.CharField(max_length=64, blank=True, default="")
    refresh_retry_key_hash = models.CharField(max_length=64, blank=True, default="")
    refresh_retry_claims = models.JSONField(default=dict, blank=True)
    signup_retry_key_hash = models.CharField(max_length=64, blank=True, default="")
    signup_retry_until = models.DateTimeField(null=True, blank=True)
    last_ip = models.GenericIPAddressField(null=True, blank=True)
    last_seen_at = models.DateTimeField(null=True, blank=True)

    is_revoked = models.BooleanField(default=False)
    revoked_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        unique_together = [("user", "device_id")]
        ordering = ["-last_seen_at"]

    def revoke(self):
        """Blacklist this device's current refresh token (if any) and
        mark the session revoked. Safe to call even if the token was
        already blacklisted/expired.
        """
        from rest_framework_simplejwt.token_blacklist.models import (
            BlacklistedToken,
            OutstandingToken,
        )

        if self.refresh_token_jti:
            outstanding = OutstandingToken.objects.filter(jti=self.refresh_token_jti).first()
            if outstanding is not None:
                BlacklistedToken.objects.get_or_create(token=outstanding)

        self.is_revoked = True
        self.revoked_at = timezone.now()
        self.signup_retry_key_hash = ""
        self.signup_retry_until = None
        self.save(update_fields=["is_revoked", "revoked_at", "signup_retry_key_hash", "signup_retry_until"])

    def __str__(self):
        return f"Device({self.user_id}, {self.platform}, revoked={self.is_revoked})"


class OTPGate(models.Model):
    """Opaque destination-purpose mutex for issuance across concurrent workers."""

    key = models.CharField(max_length=64, primary_key=True)
    updated_at = models.DateTimeField(auto_now=True)
