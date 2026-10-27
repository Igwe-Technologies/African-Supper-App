"""OTP delivery provider adapter interface.

Mirrors the mock-payment-provider pattern established in Sprint 0/1
(/docs/decisions.md): no real SMS gateway contract exists yet for
Sierra Leone (see /docs/external-services.md), so the MVP ships a
`ConsoleOTPProvider` that logs the code instead of sending it, behind
the exact same interface a real provider (e.g. Africa's Talking,
Twilio) would implement. Swapping providers later is a settings change
(`OTP_PROVIDER` env var), never a call-site change.
"""

from django.conf import settings
from django.utils.module_loading import import_string


class OTPDeliveryError(Exception):
    """Raised when an OTP could not be dispatched to the destination."""


class BaseOTPProvider:
    def send_sms(self, phone_number: str, code: str) -> None:
        raise NotImplementedError

    def send_email(self, email: str, code: str) -> None:
        raise NotImplementedError


_PROVIDER_PATHS = {
    "console": "apps.authentication.providers.console.ConsoleOTPProvider",
    # Sprint 4: real delivery adapters. "email"/"sms" select a single-channel
    # provider (raises NotImplementedError if the OTP channel it's asked to
    # deliver doesn't match); "production" combines both real SMS (Twilio)
    # and real email (SMTP) behind one provider instance. Each individually
    # falls back to dev-safe console-style logging when its own credentials
    # are unset (see the provider modules), so any of these are safe to
    # select even before real credentials are supplied.
    "email": "apps.authentication.providers.smtp_email.SMTPEmailOTPProvider",
    "sms": "apps.authentication.providers.twilio_sms.TwilioSMSProvider",
    "twilio": "apps.authentication.providers.twilio_sms.TwilioSMSProvider",
    "production": "apps.authentication.providers.production.ProductionOTPProvider",
}


def get_otp_provider() -> BaseOTPProvider:
    provider_key = getattr(settings, "OTP_PROVIDER", "console")
    if not settings.DEBUG and provider_key == "console":
        raise OTPDeliveryError("OTP delivery is not configured.")
    path = _PROVIDER_PATHS.get(provider_key, provider_key)
    provider_class = import_string(path)
    return provider_class()
