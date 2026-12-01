"""Real email OTP delivery via Django's `django.core.mail.send_mail`.

Uses whatever EMAIL_BACKEND is configured in settings (see
config/settings/base.py's Email section). By default EMAIL_BACKEND is
Django's console backend, so this provider is safe to select even
before real SMTP credentials exist - emails simply print to the server
console instead of raising, giving identical dev behavior to
ConsoleOTPProvider but through the real send_mail code path (so the
production send path itself gets exercised in dev/CI too).

`send_sms` is intentionally NOT implemented here - this provider is
email-only. Use TwilioSMSProvider (or the combined ProductionOTPProvider)
for SMS delivery.
"""

import logging
from email.utils import formataddr, parseaddr

from django.conf import settings
from django.core.mail import send_mail

from apps.core.branding import NAME, TAGLINE

from . import BaseOTPProvider, OTPDeliveryError

logger = logging.getLogger("apps.authentication.otp")


class SMTPEmailOTPProvider(BaseOTPProvider):
    def send_email(self, email: str, code: str) -> None:
        if not settings.DEBUG and settings.EMAIL_BACKEND != "django.core.mail.backends.smtp.EmailBackend":
            raise OTPDeliveryError("Email delivery is not configured.")
        subject = f"Your {NAME} verification code"
        message = (
            f"Your {NAME} verification code is {code}.\n\n"
            f"This code expires in {getattr(settings, 'OTP_TTL_MINUTES', 5)} minutes. "
            "If you did not request this code, you can safely ignore this email.\n\n"
            f"{NAME}\n{TAGLINE}"
        )
        try:
            send_mail(
                subject=subject,
                message=message,
                from_email=formataddr((NAME, parseaddr(settings.DEFAULT_FROM_EMAIL)[1])),
                recipient_list=[email],
                fail_silently=False,
            )
        except Exception as exc:  # pragma: no cover - network/SMTP failure path
            logger.error("OTP email delivery failed")
            raise OTPDeliveryError(f"Could not send email OTP: {exc}") from exc

    def send_sms(self, phone_number: str, code: str) -> None:
        raise NotImplementedError(
            "SMTPEmailOTPProvider is email-only; use TwilioSMSProvider or "
            "ProductionOTPProvider for SMS delivery."
        )
