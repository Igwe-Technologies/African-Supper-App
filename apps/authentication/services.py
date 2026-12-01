"""Authentication service layer.

Business logic lives here rather than in views/serializers so it stays
independently unit-testable and reusable (e.g. the same
`issue_otp`/`verify_otp` pair backs registration, login-by-OTP, and
password reset - only `purpose` differs).
"""

import secrets
import string

from django.conf import settings
from django.contrib.auth import get_user_model
from django.db import transaction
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
    return "".join([secrets.choice(string.digits) for _ in range(length)])


def _issue_otp_locked(*, purpose: str, phone_number: str = "", email: str = "", user=None) -> OTPCode:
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

    try:
        provider = get_otp_provider()
        if channel == OTPChannel.SMS:
            provider.send_sms(phone_number, raw_code)
        else:
            provider.send_email(email, raw_code)
    except OTPDeliveryError:
        otp.delete()
        raise

    return otp


def verify_otp(*, purpose: str, code: str, phone_number: str = "", email: str = "", user=None) -> OTPCode:
    """Validate an enabled OTP channel without bypassing target validation."""
    if not phone_number and not email:
        raise OTPVerificationError("No verification destination is available.")
    if phone_number and not settings.PHONE_OTP_ENABLED:
        raise OTPVerificationError("Phone verification is disabled.")
    if email and not settings.EMAIL_OTP_ENABLED:
        raise OTPVerificationError("Email verification is disabled.")
    qs = OTPCode.objects.filter(purpose=purpose, is_used=False)
    if user is not None:
        qs = qs.filter(user=user)
    if phone_number:
        qs = qs.filter(phone_number=phone_number)
    elif email:
        qs = qs.filter(email=email)
    else:
        raise ValueError("verify_otp requires phone_number or email")

    error = None
    with transaction.atomic():
        otp = qs.select_for_update().order_by("-created_at").first()
        if otp is None:
            error = OTPVerificationError("No pending verification code found. Please request a new one.")
        elif otp.is_expired or otp.attempts >= settings.OTP_MAX_ATTEMPTS:
            otp.is_used = True
            otp.save(update_fields=["is_used"])
            error = OTPVerificationError("Code expired or attempts exhausted. Please request a new one.")
        elif not otp.check_code(code):
            otp.attempts += 1
            otp.is_used = otp.attempts >= settings.OTP_MAX_ATTEMPTS
            otp.save(update_fields=["attempts", "is_used"])
            error = OTPVerificationError("Incorrect code.", attempts_remaining=otp.attempts_remaining)
        else:
            otp.is_used = True
            otp.save(update_fields=["is_used"])
    if error:
        raise error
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
    with transaction.atomic():
        # Lock the user even when a device row does not exist yet.
        user = User.objects.select_for_update().get(pk=user.pk, is_active=True)
        device, _ = Device.objects.get_or_create(
            user=user, device_id=device_id, defaults={"platform": platform}
        )
        device.revoke()
        device.session_key = secrets.token_hex(32)
        device.platform = platform
        device.device_name = device_name
        device.push_token = push_token
        device.last_ip = ip
        device.last_seen_at = timezone.now()
        device.is_revoked = False
        device.revoked_at = None
        refresh = RefreshToken.for_user(user)
        refresh["session_id"] = str(device.id)
        refresh["session_key"] = device.session_key
        device.refresh_token_jti = str(refresh["jti"])
        device.save()
        user.last_login_at = timezone.now()
        user.save(update_fields=["last_login_at"])
    return str(refresh.access_token), str(refresh), device


@transaction.atomic
def issue_otp(*, purpose: str, phone_number: str = "", email: str = "", user=None):
    from django.utils.crypto import salted_hmac

    from .models import OTPGate

    if phone_number and not settings.PHONE_OTP_ENABLED:
        raise OTPRequestError("Phone verification is not enabled yet. Use email and password.")
    if email and not settings.EMAIL_OTP_ENABLED:
        raise OTPRequestError("Email codes are not enabled yet. Use your password.")
    if not phone_number and not email:
        raise OTPRequestError("No verification destination is available.")
    key = salted_hmac("otp-issuance", purpose + ":" + (phone_number or email)).hexdigest()
    gate, _ = OTPGate.objects.get_or_create(key=key)
    OTPGate.objects.select_for_update().get(pk=gate.pk)
    return _issue_otp_locked(purpose=purpose, phone_number=phone_number, email=email, user=user)
