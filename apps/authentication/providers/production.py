"""Combined production OTP provider: real SMS (Twilio) + real email (SMTP).

`get_otp_provider()` only ever instantiates a single provider class and
calls either `send_sms` or `send_email` on it depending on the OTP
channel (see apps/authentication/services.py), so a deployment that
wants BOTH real SMS and real email delivery selects this provider
(`OTP_PROVIDER=production`) rather than the single-channel
`TwilioSMSProvider`/`SMTPEmailOTPProvider` classes, which each only
implement one of the two methods (and raise NotImplementedError on the
other, by design, so misconfiguration fails loudly instead of silently
no-op-ing).

Each channel independently falls back to safe dev-friendly logging if
its own credentials are missing (see the two provider classes below),
so it's safe to run with `OTP_PROVIDER=production` before any real
Twilio/SMTP credentials exist.
"""

from . import BaseOTPProvider
from .smtp_email import SMTPEmailOTPProvider
from .twilio_sms import TwilioSMSProvider


class ProductionOTPProvider(BaseOTPProvider):
    def __init__(self):
        self._sms = TwilioSMSProvider()
        self._email = SMTPEmailOTPProvider()

    def send_sms(self, phone_number: str, code: str) -> None:
        self._sms.send_sms(phone_number, code)

    def send_email(self, email: str, code: str) -> None:
        self._email.send_email(email, code)
