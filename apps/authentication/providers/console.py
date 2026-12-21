"""Development/sandbox OTP provider: logs the code instead of sending it.

Security note (see /docs/security.md §3): logging the raw OTP is
acceptable ONLY because this provider is exclusively wired up in
local/dev/sandbox environments (`OTP_PROVIDER=console`, the default).
A production deployment MUST set `OTP_PROVIDER` to a real provider path
before going live - this is called out again in /docs/external-services.md
and /docs/legal-compliance.md as an MVP-blocking dependency for launch.
"""

import logging

from apps.core.branding import NAME

from . import BaseOTPProvider

logger = logging.getLogger("apps.authentication.otp")


class ConsoleOTPProvider(BaseOTPProvider):
    @staticmethod
    def _mask_phone(phone_number: str) -> str:
        digits = "".join(ch for ch in phone_number if ch.isdigit())
        if len(digits) <= 4:
            return "***"
        return f"***{digits[-4:]}"

    @staticmethod
    def _mask_email(email: str) -> str:
        if "@" not in email:
            return "***"
        local_part, domain = email.split("@", 1)
        if not local_part:
            return f"***@{domain}"
        return f"{local_part[0]}***@{domain}"

    def send_sms(self, phone_number: str, code: str) -> None:
        masked_phone = self._mask_phone(phone_number)
        logger.info("[DEV OTP] SMS to %s: your %s code is %s", masked_phone, NAME, code)

    def send_email(self, email: str, code: str) -> None:
        masked_email = self._mask_email(email)
        logger.info("[DEV OTP] Email to %s: your %s code is %s", masked_email, NAME, code)
