"""Real SMS OTP delivery via the Twilio Programmable Messaging API.

Falls back to the same "log instead of send" behavior as
ConsoleOTPProvider whenever TWILIO_ACCOUNT_SID/TWILIO_AUTH_TOKEN/
TWILIO_FROM_NUMBER are not configured (see config/settings/base.py's
Twilio section) - this means `OTP_PROVIDER=twilio` (or the combined
`production` provider that uses this class for SMS) is always safe to
set, even in a sandbox/dev environment with no real Twilio account yet.
Once real credentials are added to `.env`, delivery switches to actually
sending SMS with zero code changes.

`send_email` is intentionally NOT implemented here - this provider is
SMS-only. Use SMTPEmailOTPProvider (or the combined ProductionOTPProvider)
for email delivery.
"""

import logging

from django.conf import settings

from apps.core.branding import NAME

from . import BaseOTPProvider, OTPDeliveryError

logger = logging.getLogger("apps.authentication.otp")


class TwilioSMSProvider(BaseOTPProvider):
    def _credentials_configured(self) -> bool:
        return bool(
            getattr(settings, "TWILIO_ACCOUNT_SID", "")
            and getattr(settings, "TWILIO_AUTH_TOKEN", "")
            and getattr(settings, "TWILIO_FROM_NUMBER", "")
        )

    def send_sms(self, phone_number: str, code: str) -> None:
        message_body = f"Your {NAME} verification code is {code}."

        if not self._credentials_configured():
            if not settings.DEBUG:
                raise OTPDeliveryError("SMS provider is not configured.")
            # No real Twilio account configured yet - degrade gracefully to
            # the same dev-friendly logging ConsoleOTPProvider uses, rather
            # than raising and blocking every OTP request in environments
            # that haven't been given real credentials yet.
            logger.warning(
                "[TWILIO OTP - NOT CONFIGURED] TWILIO_ACCOUNT_SID/AUTH_TOKEN/"
                "FROM_NUMBER are not set; SMS to %s NOT actually sent. Code: %s",
                phone_number,
                code,
            )
            return

        try:
            # Imported lazily so environments that never select a Twilio-
            # backed provider don't need the `twilio` package installed.
            from twilio.base.exceptions import TwilioRestException
            from twilio.rest import Client

            client = Client(settings.TWILIO_ACCOUNT_SID, settings.TWILIO_AUTH_TOKEN)
            client.messages.create(
                body=message_body,
                from_=settings.TWILIO_FROM_NUMBER,
                to=phone_number,
            )
        except TwilioRestException as exc:  # pragma: no cover - network failure path
            logger.error("SMS provider rejected delivery")
            raise OTPDeliveryError(f"Could not send SMS OTP: {exc}") from exc
        except Exception as exc:  # pragma: no cover - network/import failure path
            logger.error("SMS delivery failed")
            raise OTPDeliveryError(f"Could not send SMS OTP: {exc}") from exc

    def send_email(self, email: str, code: str) -> None:
        raise NotImplementedError(
            "TwilioSMSProvider is SMS-only; use SMTPEmailOTPProvider or "
            "ProductionOTPProvider for email delivery."
        )
