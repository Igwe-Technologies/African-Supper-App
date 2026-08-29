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
}


def get_otp_provider() -> BaseOTPProvider:
    provider_key = getattr(settings, "OTP_PROVIDER", "console")
    path = _PROVIDER_PATHS.get(provider_key, provider_key)
    provider_class = import_string(path)
    return provider_class()
