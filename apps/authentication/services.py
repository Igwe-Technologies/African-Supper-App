"""Authentication service layer.

Business logic lives here rather than in views/serializers so it stays
independently unit-testable and reusable (e.g. the same
`issue_otp`/`verify_otp` pair backs registration, login-by-OTP, and
password reset - only `purpose` differs).
"""

import random
import string

from django.conf import settings
from django.contrib.auth import get_user_model
from django.utils import timezone
from rest_framework_simplejwt.tokens import RefreshToken

from .models import Device, OTPChannel, OTPCode
from .providers import OTPDeliveryError, get_otp_provider

User = get_user_model()


class OTPRequestError(Exception):
    """Raised for user-facing OTP request failures (cooldown, etc.)."""


class OTPVerificationError(Exception):
    """Raised for user-facing OTP verification failures."""

    def __init__(self, message, *, attempts_remaining=None):
        super().__init__(message)
        self.attempts_remaining = attempts_remaining


def _generate_code() -> str:
    length = getattr(settings, "OTP_CODE_LENGTH", 6)
    return "".join(random.choices(string.digits, k=length))


def issue_otp(*, purpose: str, phone_number: str = "", email: str = "", user=None) -> OTPCode:
    """Create a new OTP row, invalidate prior unused OTPs of the same
    purpose+destination (so only the latest code is ever valid), and
    dispatch it via the configured provider.
    """
    if not phone_number and not email:
        raise ValueError("issue_otp requires phone_number and/or email")

    channel = OTPChannel.SMS if phone_number else OTPChannel.EMAIL

    cooldown_seconds = getattr(settings, "OTP_RESEND_COOLDOWN_SECONDS", 60)
    recent_qs = OTPCode.objects.filter(purpose=purpose, is_used=False)
    if phone_number:
        recent_qs = recent_qs.filter(phone_number=phone_number)
    else:
        recent_qs = recent_qs.filter(email=email)

    most_recent = recent_qs.order_by("-created_at").first()
    if most_recent is not None:
        elapsed = (timezone.now() - most_recent.created_at).total_seconds()
        if elapsed < cooldown_seconds:
            raise OTPRequestError(
                f"Please wait {int(cooldown_seconds - elapsed)}s before requesting another code."
            )

    # Invalidate any still-pending OTPs for this destination/purpose so
    # only the code we're about to send is ever accepted.
    recent_qs.update(is_used=True)

    raw_code = _generate_code()
    ttl_minutes = getattr(settings, "OTP_TTL_MINUTES", 5)

    otp = OTPCode(
        user=user,
        phone_number=phone_number,
        email=email,
        channel=channel,
        purpose=purpose,
        expires_at=timezone.now() + timezone.timedelta(minutes=ttl_minutes),
    )
    otp.set_code(raw_code)
    otp.save()

    provider = get_otp_provider()
    try:
        if channel == OTPChannel.SMS:
            provider.send_sms(phone_number, raw_code)
        else:
            provider.send_email(email, raw_code)
    except OTPDeliveryError:
        otp.delete()
        raise

    return otp


def verify_otp(*, purpose: str, code: str, phone_number: str = "", email: str = "") -> OTPCode:
    """Validate a submitted OTP code. Raises OTPVerificationError with a
    user-facing message on any failure (not found/expired/wrong code/too
    many attempts) per US-2.2's acceptance criteria.
    """
    qs = OTPCode.objects.filter(purpose=purpose, is_used=False)
    if phone_number:
        qs = qs.filter(phone_number=phone_number)
    elif email:
        qs = qs.filter(email=email)
    else:
        raise ValueError("verify_otp requires phone_number or email")

    otp = qs.order_by("-created_at").first()
    if otp is None:
        raise OTPVerificationError("No pending verification code found. Please request a new one.")

    if otp.is_expired:
        otp.is_used = True
        otp.save(update_fields=["is_used"])
        raise OTPVerificationError("This code has expired. Please request a new one.")

    if otp.attempts >= settings.OTP_MAX_ATTEMPTS:
        otp.is_used = True
        otp.save(update_fields=["is_used"])
        raise OTPVerificationError("Too many incorrect attempts. Please request a new one.")

    if not otp.check_code(code):
        otp.attempts += 1
        otp.save(update_fields=["attempts"])
        remaining = otp.attempts_remaining
        if remaining <= 0:
            otp.is_used = True
            otp.save(update_fields=["is_used"])
            raise OTPVerificationError(
                "Too many incorrect attempts. Please request a new one.",
                attempts_remaining=0,
            )
        raise OTPVerificationError(
            f"Incorrect code. {remaining} attempt(s) remaining.",
            attempts_remaining=remaining,
        )

    otp.is_used = True
    otp.save(update_fields=["is_used"])
    return otp


def issue_tokens_for_device(
    *, user, device_id: str, platform: str, device_name: str = "", push_token: str = "", ip: str | None = None
) -> tuple[str, str, Device]:
    """Create/refresh a `Device` session row and issue a fresh JWT pair.

    Reused by registration completion, OTP login, and password login
    (US-2.3/US-2.4) so every path that "logs a user in" creates a
    consistent, revocable session record instead of duplicating token
    issuance logic.
    """
    refresh = RefreshToken.for_user(user)
    access = refresh.access_token

    device, _created = Device.objects.update_or_create(
        user=user,
        device_id=device_id,
        defaults={
            "platform": platform,
            "device_name": device_name,
            "push_token": push_token,
            "refresh_token_jti": str(refresh["jti"]),
            "last_ip": ip,
            "last_seen_at": timezone.now(),
            "is_revoked": False,
            "revoked_at": None,
        },
    )

    user.last_login_at = timezone.now()
    user.save(update_fields=["last_login_at"])

    return str(access), str(refresh), device
