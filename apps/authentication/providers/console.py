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
    def send_sms(self, phone_number: str, code: str) -> None:
        logger.info("[DEV OTP] SMS to %s: your %s code is %s", phone_number, NAME, code)

    def send_email(self, email: str, code: str) -> None:
        logger.info("[DEV OTP] Email to %s: your %s code is %s", email, NAME, code)
