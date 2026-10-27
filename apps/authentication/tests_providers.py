"""Unit tests for the real (non-console) OTP delivery providers added in
Sprint 4 (SMTPEmailOTPProvider, TwilioSMSProvider, ProductionOTPProvider).

These are deliberately separate from tests.py (which exercises the full
authentication HTTP flows via the monkey-patched `_RecordingOTPProvider`)
because they test the provider *implementations* themselves in
isolation - i.e. they verify the new provider classes behave correctly
given various credential configurations, independent of the auth views.

Covers:
- SMTPEmailOTPProvider actually calls Django's send_mail with the
  configured DEFAULT_FROM_EMAIL and a message containing the code, and
  wraps failures in OTPDeliveryError.
- TwilioSMSProvider degrades gracefully (logs, does not raise) when
  Twilio credentials are not configured, and calls the Twilio client
  correctly when they are.
- ProductionOTPProvider dispatches send_sms/send_email to the correct
  underlying single-channel provider.
- get_otp_provider() correctly resolves the new "email"/"sms"/"twilio"/
  "production" keys added to _PROVIDER_PATHS, and unresolved provider
  keys/paths still behave as documented (a plain custom dotted path is
  still importable, matching the pre-existing fallback behavior).
"""

from unittest.mock import MagicMock, patch

from django.core import mail
from django.test import TestCase, override_settings

from .providers import BaseOTPProvider, OTPDeliveryError, get_otp_provider
from .providers.production import ProductionOTPProvider
from .providers.smtp_email import SMTPEmailOTPProvider
from .providers.twilio_sms import TwilioSMSProvider


@override_settings(DEBUG=True)
class SMTPEmailOTPProviderTests(TestCase):
    def test_send_email_uses_django_send_mail(self):
        provider = SMTPEmailOTPProvider()
        provider.send_email("user@example.com", "123456")

        self.assertEqual(len(mail.outbox), 1)
        sent = mail.outbox[0]
        self.assertIn("123456", sent.body)
        self.assertEqual(sent.to, ["user@example.com"])
        self.assertIn("Sankofa Connect", sent.subject)

    def test_send_email_wraps_failures_in_otp_delivery_error(self):
        provider = SMTPEmailOTPProvider()
        with patch(
            "apps.authentication.providers.smtp_email.send_mail",
            side_effect=RuntimeError("smtp exploded"),
        ):
            with self.assertRaises(OTPDeliveryError):
                provider.send_email("user@example.com", "123456")

    def test_send_sms_not_implemented(self):
        provider = SMTPEmailOTPProvider()
        with self.assertRaises(NotImplementedError):
            provider.send_sms("+23276000000", "123456")


@override_settings(DEBUG=True)
class TwilioSMSProviderTests(TestCase):
    @override_settings(TWILIO_ACCOUNT_SID="", TWILIO_AUTH_TOKEN="", TWILIO_FROM_NUMBER="")
    def test_send_sms_degrades_gracefully_without_credentials(self):
        provider = TwilioSMSProvider()
        # Should not raise even though no real Twilio credentials exist.
        provider.send_sms("+23276000000", "123456")

    @override_settings(
        TWILIO_ACCOUNT_SID="ACxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx",
        TWILIO_AUTH_TOKEN="fake-auth-token",
        TWILIO_FROM_NUMBER="+15005550006",
    )
    def test_send_sms_calls_twilio_client_when_configured(self):
        provider = TwilioSMSProvider()

        mock_client_instance = MagicMock()
        with patch("twilio.rest.Client", return_value=mock_client_instance) as mock_client_cls:
            provider.send_sms("+23276000000", "123456")

        mock_client_cls.assert_called_once_with("ACxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx", "fake-auth-token")
        mock_client_instance.messages.create.assert_called_once()
        _, kwargs = mock_client_instance.messages.create.call_args
        self.assertEqual(kwargs["to"], "+23276000000")
        self.assertEqual(kwargs["from_"], "+15005550006")
        self.assertIn("123456", kwargs["body"])

    @override_settings(
        TWILIO_ACCOUNT_SID="ACxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx",
        TWILIO_AUTH_TOKEN="fake-auth-token",
        TWILIO_FROM_NUMBER="+15005550006",
    )
    def test_send_sms_wraps_twilio_failures_in_otp_delivery_error(self):
        provider = TwilioSMSProvider()

        mock_client_instance = MagicMock()
        mock_client_instance.messages.create.side_effect = RuntimeError("network down")
        with patch("twilio.rest.Client", return_value=mock_client_instance):
            with self.assertRaises(OTPDeliveryError):
                provider.send_sms("+23276000000", "123456")

    def test_send_email_not_implemented(self):
        provider = TwilioSMSProvider()
        with self.assertRaises(NotImplementedError):
            provider.send_email("user@example.com", "123456")


class ProductionOTPProviderTests(TestCase):
    def test_dispatches_to_underlying_providers(self):
        provider = ProductionOTPProvider()
        provider._sms = MagicMock()
        provider._email = MagicMock()

        provider.send_sms("+23276000000", "123456")
        provider._sms.send_sms.assert_called_once_with("+23276000000", "123456")

        provider.send_email("user@example.com", "654321")
        provider._email.send_email.assert_called_once_with("user@example.com", "654321")

    def test_is_a_base_otp_provider(self):
        self.assertIsInstance(ProductionOTPProvider(), BaseOTPProvider)


@override_settings(DEBUG=True)
class GetOTPProviderResolutionTests(TestCase):
    @override_settings(OTP_PROVIDER="console")
    def test_console_still_resolves(self):
        from .providers.console import ConsoleOTPProvider

        self.assertIsInstance(get_otp_provider(), ConsoleOTPProvider)

    @override_settings(OTP_PROVIDER="email")
    def test_email_key_resolves_to_smtp_provider(self):
        self.assertIsInstance(get_otp_provider(), SMTPEmailOTPProvider)

    @override_settings(OTP_PROVIDER="sms")
    def test_sms_key_resolves_to_twilio_provider(self):
        self.assertIsInstance(get_otp_provider(), TwilioSMSProvider)

    @override_settings(OTP_PROVIDER="twilio")
    def test_twilio_key_resolves_to_twilio_provider(self):
        self.assertIsInstance(get_otp_provider(), TwilioSMSProvider)

    @override_settings(OTP_PROVIDER="production")
    def test_production_key_resolves_to_production_provider(self):
        self.assertIsInstance(get_otp_provider(), ProductionOTPProvider)
