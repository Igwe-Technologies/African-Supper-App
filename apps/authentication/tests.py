"""Automated tests for the authentication module (Sprint 2).

Covers every flow required by the sprint brief: registration, login
(phone + email, password + OTP), OTP verification edge cases, password
reset, password change, token refresh/rotation + blacklist, logout,
device/session management, account activation/deactivation, rate
limiting, and input validation. Organized by feature area so a single
failing flow is easy to isolate.

Notes on approach:
- Uses DRF's `APITestCase` + `reverse()` (namespaced `authentication:`
  URLs) rather than hard-coded paths, so a path rename only breaks the
  urls.py, not every test.
- OTP codes can't be read from the HTTP response (by design - they're
  only ever delivered out-of-band), so tests fetch the current code via
  the `OTPCode` model directly. This exercises the same model
  hash/lookup path as production while avoiding the console-log parsing
  that manual smoke testing (necessarily) used.
- Cache-backed throttling persists across tests using the same cache
  backend/keys, so `throttling_tests` clears the cache in `setUp`/
  `tearDown` to keep test order independent.
"""

from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.test import override_settings
from django.urls import reverse
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APITestCase

from .models import Device, OTPCode, OTPPurpose

User = get_user_model()

STRONG_PASSWORD = "Correct-Horse-42!"
OTHER_STRONG_PASSWORD = "Battery-Staple-99!"
WEAK_PASSWORD = "12345"


class _RecordingOTPProvider:
    """Test double for the OTP provider that records the plaintext code
    instead of "sending" it anywhere, so tests can assert against a
    known value without scraping logs (unlike manual/live smoke testing,
    which reasonably used the console provider's log output).
    """

    sent_sms: list[tuple[str, str]] = []
    sent_email: list[tuple[str, str]] = []

    def send_sms(self, phone_number, code):
        _RecordingOTPProvider.sent_sms.append((phone_number, code))

    def send_email(self, email, code):
        _RecordingOTPProvider.sent_email.append((email, code))

    @classmethod
    def reset(cls):
        cls.sent_sms = []
        cls.sent_email = []

    @classmethod
    def last_sms_code(cls) -> str:
        return cls.sent_sms[-1][1]

    @classmethod
    def last_email_code(cls) -> str:
        return cls.sent_email[-1][1]


def _patch_otp_provider(test_case):
    """Swap the real (console) OTP provider for the recording double for
    the duration of a test case.
    """
    import apps.authentication.services as services_module

    _RecordingOTPProvider.reset()
    original = services_module.get_otp_provider
    services_module.get_otp_provider = lambda: _RecordingOTPProvider()
    test_case.addCleanup(lambda: setattr(services_module, "get_otp_provider", original))


class AuthTestCase(APITestCase):
    """Shared base: patches the OTP provider so every subclass can read
    back the exact code that was "sent" without parsing logs, and clears
    the throttle cache before/after each test. The throttle cache is
    backed by Redis (settings.CACHES), which is NOT wrapped in Django's
    per-test DB transaction rollback, so without this every test would
    otherwise inherit rate-limit counters left behind by whichever test
    ran before it in the same destination/IP scope.
    """

    def setUp(self):
        super().setUp()
        cache.clear()
        self.addCleanup(cache.clear)
        _patch_otp_provider(self)

    def device_payload(self, **overrides):
        payload = {
            "device_id": "test-device-1",
            "platform": "android",
            "device_name": "Test Phone",
        }
        payload.update(overrides)
        return payload


# ---------------------------------------------------------------------------
# Registration (US-2.1 / US-2.2)
# ---------------------------------------------------------------------------
class RegistrationTests(AuthTestCase):
    def test_register_request_sends_otp(self):
        url = reverse("authentication:register-request")
        response = self.client.post(url, {"phone_number": "+23276100001"}, format="json")
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(_RecordingOTPProvider.sent_sms[-1][0], "+23276100001")
        self.assertTrue(
            OTPCode.objects.filter(phone_number="+23276100001", purpose=OTPPurpose.REGISTRATION).exists()
        )

    def test_register_request_rejects_invalid_phone_format(self):
        url = reverse("authentication:register-request")
        response = self.client.post(url, {"phone_number": "0771234567"}, format="json")
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data["code"], "validation_error")

    def test_register_request_rejects_weak_password(self):
        url = reverse("authentication:register-request")
        response = self.client.post(
            url, {"phone_number": "+23276100002", "password": WEAK_PASSWORD}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_register_verify_creates_account_and_issues_tokens(self):
        phone = "+23276100003"
        req_url = reverse("authentication:register-request")
        self.client.post(req_url, {"phone_number": phone}, format="json")
        code = _RecordingOTPProvider.last_sms_code()

        verify_url = reverse("authentication:register-verify")
        response = self.client.post(
            verify_url,
            {
                "phone_number": phone,
                "code": code,
                "password": STRONG_PASSWORD,
                **self.device_payload(),
            },
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertIn("access", response.data)
        self.assertIn("refresh", response.data)
        self.assertNotIn("password", response.data["user"])
        self.assertEqual(response.data["user"]["phone_number"], phone)
        self.assertTrue(response.data["user"]["phone_verified"])

        user = User.objects.get(phone_number=phone)
        self.assertTrue(user.check_password(STRONG_PASSWORD))
        self.assertTrue(Device.objects.filter(user=user, device_id="test-device-1").exists())

    def test_register_verify_rejects_wrong_code(self):
        phone = "+23276100004"
        self.client.post(reverse("authentication:register-request"), {"phone_number": phone}, format="json")

        verify_url = reverse("authentication:register-verify")
        response = self.client.post(
            verify_url,
            {"phone_number": phone, "code": "000000", **self.device_payload()},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data["code"], "otp_invalid")
        self.assertIn("attempts_remaining", response.data)

    def test_register_verify_rejects_expired_code(self):
        phone = "+23276100005"
        self.client.post(reverse("authentication:register-request"), {"phone_number": phone}, format="json")
        code = _RecordingOTPProvider.last_sms_code()

        otp = OTPCode.objects.filter(phone_number=phone, purpose=OTPPurpose.REGISTRATION).latest("created_at")
        otp.expires_at = timezone.now() - timezone.timedelta(minutes=1)
        otp.save(update_fields=["expires_at"])

        response = self.client.post(
            reverse("authentication:register-verify"),
            {"phone_number": phone, "code": code, **self.device_payload()},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data["code"], "otp_invalid")
        self.assertIn("expired", response.data["detail"].lower())

    def test_register_verify_exhausts_attempts_after_max_wrong_codes(self):
        phone = "+23276100006"
        self.client.post(reverse("authentication:register-request"), {"phone_number": phone}, format="json")
        verify_url = reverse("authentication:register-verify")

        # OTP_MAX_ATTEMPTS = 5 (settings). Submit 5 wrong codes.
        last_response = None
        for _ in range(5):
            last_response = self.client.post(
                verify_url,
                {"phone_number": phone, "code": "111111", **self.device_payload()},
                format="json",
            )
        self.assertEqual(last_response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(last_response.data.get("attempts_remaining"), 0)

        # The (now-invalidated) OTP even with the *correct* code should
        # no longer verify - a fresh code must be requested.
        code = _RecordingOTPProvider.last_sms_code()
        response = self.client.post(
            verify_url,
            {"phone_number": phone, "code": code, **self.device_payload()},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_register_verify_rejects_duplicate_already_verified_phone(self):
        phone = "+23276100007"
        User.objects.create_user(phone_number=phone, password=STRONG_PASSWORD)
        User.objects.filter(phone_number=phone).update(phone_verified=True)

        self.client.post(reverse("authentication:register-request"), {"phone_number": phone}, format="json")
        # Registration request itself is blocked at the serializer level
        # for an already-verified phone.
        response = self.client.post(
            reverse("authentication:register-request"), {"phone_number": phone}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_register_never_exposes_password_hash(self):
        phone = "+23276100008"
        self.client.post(reverse("authentication:register-request"), {"phone_number": phone}, format="json")
        code = _RecordingOTPProvider.last_sms_code()
        response = self.client.post(
            reverse("authentication:register-verify"),
            {"phone_number": phone, "code": code, "password": STRONG_PASSWORD, **self.device_payload()},
            format="json",
        )
        body_str = str(response.data)
        self.assertNotIn(STRONG_PASSWORD, body_str)
        self.assertNotIn("password_hash", body_str)
        self.assertNotIn("pbkdf2", body_str.lower())


# ---------------------------------------------------------------------------
# Phone OTP login
# ---------------------------------------------------------------------------
class PhoneOTPLoginTests(AuthTestCase):
    def setUp(self):
        super().setUp()
        self.phone = "+23276100101"
        self.user = User.objects.create_user(phone_number=self.phone, password=STRONG_PASSWORD)
        self.user.phone_verified = True
        self.user.save(update_fields=["phone_verified"])

    def test_otp_login_request_returns_generic_message_for_existing_user(self):
        response = self.client.post(
            reverse("authentication:otp-login-request"), {"phone_number": self.phone}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertTrue(OTPCode.objects.filter(phone_number=self.phone, purpose=OTPPurpose.LOGIN).exists())

    def test_otp_login_request_same_generic_message_for_unknown_number_no_enumeration(self):
        known = self.client.post(
            reverse("authentication:otp-login-request"), {"phone_number": self.phone}, format="json"
        )
        unknown = self.client.post(
            reverse("authentication:otp-login-request"), {"phone_number": "+23276199999"}, format="json"
        )
        self.assertEqual(known.status_code, unknown.status_code)
        self.assertEqual(known.data["detail"], unknown.data["detail"])
        # And no OTP row/side effect for the unknown number.
        self.assertFalse(OTPCode.objects.filter(phone_number="+23276199999").exists())

    def test_otp_login_verify_success_issues_tokens(self):
        self.client.post(
            reverse("authentication:otp-login-request"), {"phone_number": self.phone}, format="json"
        )
        code = _RecordingOTPProvider.last_sms_code()

        response = self.client.post(
            reverse("authentication:otp-login-verify"),
            {"phone_number": self.phone, "code": code, **self.device_payload()},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIn("access", response.data)
        self.assertIn("refresh", response.data)

    def test_otp_login_verify_rejects_deactivated_account(self):
        self.user.is_active = False
        self.user.save(update_fields=["is_active"])
        self.client.post(
            reverse("authentication:otp-login-request"), {"phone_number": self.phone}, format="json"
        )

        response = self.client.post(
            reverse("authentication:otp-login-verify"),
            {"phone_number": self.phone, "code": "000000", **self.device_payload()},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(response.data["code"], "account_deactivated")


# ---------------------------------------------------------------------------
# Password login (phone)
# ---------------------------------------------------------------------------
class PasswordLoginTests(AuthTestCase):
    def setUp(self):
        super().setUp()
        self.phone = "+23276100201"
        self.user = User.objects.create_user(phone_number=self.phone, password=STRONG_PASSWORD)
        self.user.phone_verified = True
        self.user.save(update_fields=["phone_verified"])

    def test_login_success(self):
        response = self.client.post(
            reverse("authentication:password-login"),
            {"phone_number": self.phone, "password": STRONG_PASSWORD, **self.device_payload()},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIn("access", response.data)
        self.assertIn("refresh", response.data)
        self.assertEqual(response.data["user"]["phone_number"], self.phone)

    def test_login_wrong_password_and_nonexistent_user_return_identical_error_shape(self):
        wrong_pw = self.client.post(
            reverse("authentication:password-login"),
            {"phone_number": self.phone, "password": "WrongPassword1!", **self.device_payload()},
            format="json",
        )
        no_user = self.client.post(
            reverse("authentication:password-login"),
            {"phone_number": "+23276199998", "password": "WrongPassword1!", **self.device_payload()},
            format="json",
        )
        self.assertEqual(wrong_pw.status_code, status.HTTP_401_UNAUTHORIZED)
        self.assertEqual(no_user.status_code, status.HTTP_401_UNAUTHORIZED)
        self.assertEqual(wrong_pw.data["detail"], no_user.data["detail"])
        self.assertEqual(wrong_pw.data["code"], no_user.data["code"])

    def test_login_rejects_deactivated_account(self):
        self.user.is_active = False
        self.user.save(update_fields=["is_active"])
        response = self.client.post(
            reverse("authentication:password-login"),
            {"phone_number": self.phone, "password": STRONG_PASSWORD, **self.device_payload()},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(response.data["code"], "account_deactivated")

    def test_login_response_never_contains_password(self):
        response = self.client.post(
            reverse("authentication:password-login"),
            {"phone_number": self.phone, "password": STRONG_PASSWORD, **self.device_payload()},
            format="json",
        )
        self.assertNotIn("password", str(response.data))

    def test_login_creates_device_session(self):
        self.client.post(
            reverse("authentication:password-login"),
            {"phone_number": self.phone, "password": STRONG_PASSWORD, **self.device_payload()},
            format="json",
        )
        self.assertTrue(Device.objects.filter(user=self.user, device_id="test-device-1").exists())


# ---------------------------------------------------------------------------
# Email authentication
# ---------------------------------------------------------------------------
class EmailAuthTests(AuthTestCase):
    def setUp(self):
        super().setUp()
        self.phone = "+23276100301"
        self.email = "ama@example.com"
        self.user = User.objects.create_user(phone_number=self.phone, password=STRONG_PASSWORD)
        self.user.phone_verified = True
        self.user.email = self.email
        self.user.email_verified = True
        self.user.save(update_fields=["phone_verified", "email", "email_verified"])

    def test_email_password_login_success(self):
        response = self.client.post(
            reverse("authentication:email-password-login"),
            {"email": self.email, "password": STRONG_PASSWORD, **self.device_payload()},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIn("access", response.data)

    def test_email_password_login_wrong_password_and_unknown_email_identical_shape(self):
        wrong_pw = self.client.post(
            reverse("authentication:email-password-login"),
            {"email": self.email, "password": "Nope123!Wrong", **self.device_payload()},
            format="json",
        )
        unknown = self.client.post(
            reverse("authentication:email-password-login"),
            {"email": "nobody@example.com", "password": "Nope123!Wrong", **self.device_payload()},
            format="json",
        )
        self.assertEqual(wrong_pw.status_code, status.HTTP_401_UNAUTHORIZED)
        self.assertEqual(unknown.status_code, status.HTTP_401_UNAUTHORIZED)
        self.assertEqual(wrong_pw.data["detail"], unknown.data["detail"])

    def test_email_otp_login_request_and_verify(self):
        req = self.client.post(
            reverse("authentication:email-otp-login-request"), {"email": self.email}, format="json"
        )
        self.assertEqual(req.status_code, status.HTTP_200_OK)
        code = _RecordingOTPProvider.last_email_code()

        verify = self.client.post(
            reverse("authentication:email-otp-login-verify"),
            {"email": self.email, "code": code, **self.device_payload()},
            format="json",
        )
        self.assertEqual(verify.status_code, status.HTTP_200_OK)
        self.assertIn("access", verify.data)

    def test_email_otp_login_request_no_enumeration_for_unknown_email(self):
        known = self.client.post(
            reverse("authentication:email-otp-login-request"), {"email": self.email}, format="json"
        )
        unknown = self.client.post(
            reverse("authentication:email-otp-login-request"),
            {"email": "ghost@example.com"},
            format="json",
        )
        self.assertEqual(known.data["detail"], unknown.data["detail"])
        self.assertFalse(OTPCode.objects.filter(email="ghost@example.com").exists())

    def test_email_verify_request_and_confirm_attaches_email_to_phone_only_account(self):
        phone_only_user = User.objects.create_user(phone_number="+23276100302", password=STRONG_PASSWORD)
        phone_only_user.phone_verified = True
        phone_only_user.save(update_fields=["phone_verified"])

        access = self._access_token_for(phone_only_user)
        new_email = "kojo@example.com"

        req = self.client.post(
            reverse("authentication:email-verify-request"),
            {"email": new_email},
            format="json",
            HTTP_AUTHORIZATION=f"Bearer {access}",
        )
        self.assertEqual(req.status_code, status.HTTP_200_OK)
        code = _RecordingOTPProvider.last_email_code()

        confirm = self.client.post(
            reverse("authentication:email-verify-confirm"),
            {"email": new_email, "code": code},
            format="json",
            HTTP_AUTHORIZATION=f"Bearer {access}",
        )
        self.assertEqual(confirm.status_code, status.HTTP_200_OK)
        self.assertTrue(confirm.data["email_verified"])
        self.assertEqual(confirm.data["email"], new_email)

        phone_only_user.refresh_from_db()
        self.assertEqual(phone_only_user.email, new_email)
        self.assertTrue(phone_only_user.email_verified)

    def test_email_verify_request_rejects_email_already_taken_by_another_account(self):
        other_user = User.objects.create_user(phone_number="+23276100303", password=STRONG_PASSWORD)
        other_user.phone_verified = True
        other_user.save(update_fields=["phone_verified"])
        access = self._access_token_for(other_user)

        response = self.client.post(
            reverse("authentication:email-verify-request"),
            {"email": self.email},  # already verified on self.user
            format="json",
            HTTP_AUTHORIZATION=f"Bearer {access}",
        )
        self.assertEqual(response.status_code, status.HTTP_409_CONFLICT)

    def test_email_verify_request_requires_authentication(self):
        response = self.client.post(
            reverse("authentication:email-verify-request"), {"email": "anon@example.com"}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)

    def _access_token_for(self, user):

        return __import__(
            "apps.authentication.services", fromlist=["issue_tokens_for_device"]
        ).issue_tokens_for_device(user=user, device_id="fixture", platform="web")[0]


# ---------------------------------------------------------------------------
# Token refresh / rotation / blacklist + logout (US-2.5)
# ---------------------------------------------------------------------------
class TokenRefreshAndLogoutTests(AuthTestCase):
    def setUp(self):
        super().setUp()
        self.phone = "+23276100401"
        self.user = User.objects.create_user(phone_number=self.phone, password=STRONG_PASSWORD)
        self.user.phone_verified = True
        self.user.save(update_fields=["phone_verified"])
        login = self.client.post(
            reverse("authentication:password-login"),
            {"phone_number": self.phone, "password": STRONG_PASSWORD, **self.device_payload()},
            format="json",
        )
        self.access = login.data["access"]
        self.refresh = login.data["refresh"]

    def retry_refresh(self, token=None, request_id="c19f3274-4f47-456f-97ca-8fb498a57be2"):
        return self.client.post(
            reverse("authentication:token-refresh"),
            {"refresh": token or self.refresh, "request_id": request_id},
            format="json",
        )

    def test_lost_response_retry_recovers_current_refresh(self):
        first = self.retry_refresh()
        self.assertEqual(first.status_code, 200)
        retry = self.retry_refresh()
        self.assertEqual(retry.status_code, 200)
        self.assertEqual(first.data["refresh"], retry.data["refresh"])
        self.assertEqual(self.retry_refresh(first.data["refresh"]).status_code, 200)

    def test_retry_requires_the_original_request_secret(self):
        self.assertEqual(self.retry_refresh().status_code, 200)
        self.assertEqual(
            self.retry_refresh(request_id="332f3274-4f47-456f-97ca-8fb498a57be2").status_code, 401
        )
        self.assertEqual(
            self.client.post(
                reverse("authentication:token-refresh"), {"refresh": self.refresh}, format="json"
            ).status_code,
            401,
        )

    def test_retry_cannot_recover_after_session_revocation(self):
        self.retry_refresh()
        Device.objects.get(user=self.user).revoke()
        self.assertEqual(self.retry_refresh().status_code, 401)

    def test_retry_cannot_recover_for_inactive_account(self):
        self.retry_refresh()
        self.user.is_active = False
        self.user.save(update_fields=["is_active"])
        self.assertEqual(self.retry_refresh().status_code, 401)

    def test_retry_receipt_only_recovers_the_most_recent_rotation(self):
        first = self.retry_refresh()
        self.assertEqual(self.retry_refresh(first.data["refresh"]).status_code, 200)
        self.assertEqual(self.retry_refresh().status_code, 401)

    def test_retry_does_not_accept_access_tokens(self):
        self.assertEqual(self.retry_refresh(self.access).status_code, 401)

    def test_retry_credentials_are_not_stored_as_plaintext(self):
        self.retry_refresh()
        device = Device.objects.get(user=self.user)
        self.assertEqual(len(device.refresh_retry_token_hash), 64)
        self.assertEqual(len(device.refresh_retry_key_hash), 64)
        self.assertNotIn(self.refresh, str(device.refresh_retry_claims))

    def test_token_refresh_returns_new_rotated_pair(self):
        response = self.client.post(
            reverse("authentication:token-refresh"), {"refresh": self.refresh}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIn("access", response.data)
        self.assertIn("refresh", response.data)
        self.assertNotEqual(response.data["refresh"], self.refresh)
        self.assertNotEqual(response.data["access"], self.access)

    def test_token_refresh_updates_device_jti(self):
        device = Device.objects.get(user=self.user, device_id="test-device-1")
        original_jti = device.refresh_token_jti

        response = self.client.post(
            reverse("authentication:token-refresh"), {"refresh": self.refresh}, format="json"
        )
        device.refresh_from_db()
        self.assertNotEqual(device.refresh_token_jti, original_jti)
        self.assertEqual(response.status_code, status.HTTP_200_OK)

    def test_old_refresh_token_cannot_be_reused_after_rotation(self):
        self.client.post(reverse("authentication:token-refresh"), {"refresh": self.refresh}, format="json")
        # Reusing the same (now-blacklisted) refresh token must fail.
        reuse = self.client.post(
            reverse("authentication:token-refresh"), {"refresh": self.refresh}, format="json"
        )
        self.assertEqual(reuse.status_code, status.HTTP_401_UNAUTHORIZED)

    def test_invalid_refresh_token_rejected(self):
        response = self.client.post(
            reverse("authentication:token-refresh"), {"refresh": "not-a-real-token"}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)
        self.assertEqual(response.data["code"], "token_invalid")

    def test_logout_blacklists_refresh_token_and_revokes_device(self):
        response = self.client.post(
            reverse("authentication:logout"),
            {"refresh": self.refresh},
            format="json",
            HTTP_AUTHORIZATION=f"Bearer {self.access}",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)

        device = Device.objects.get(user=self.user, device_id="test-device-1")
        self.assertTrue(device.is_revoked)

        reuse = self.client.post(
            reverse("authentication:token-refresh"), {"refresh": self.refresh}, format="json"
        )
        self.assertEqual(reuse.status_code, status.HTTP_401_UNAUTHORIZED)

    def test_logout_requires_authentication(self):
        response = self.client.post(
            reverse("authentication:logout"), {"refresh": self.refresh}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)


# ---------------------------------------------------------------------------
# Password reset (forgot password) + password change
# ---------------------------------------------------------------------------
class PasswordResetTests(AuthTestCase):
    def setUp(self):
        super().setUp()
        self.phone = "+23276100501"
        self.user = User.objects.create_user(phone_number=self.phone, password=STRONG_PASSWORD)
        self.user.phone_verified = True
        self.user.save(update_fields=["phone_verified"])

    def test_reset_request_no_enumeration(self):
        known = self.client.post(
            reverse("authentication:password-reset-request"), {"phone_number": self.phone}, format="json"
        )
        unknown = self.client.post(
            reverse("authentication:password-reset-request"),
            {"phone_number": "+23276199997"},
            format="json",
        )
        self.assertEqual(known.data["detail"], unknown.data["detail"])

    def test_reset_confirm_changes_password_and_revokes_all_devices(self):
        # Establish two active device sessions first.
        self.client.post(
            reverse("authentication:password-login"),
            {"phone_number": self.phone, "password": STRONG_PASSWORD, **self.device_payload(device_id="d1")},
            format="json",
        )
        self.client.post(
            reverse("authentication:password-login"),
            {"phone_number": self.phone, "password": STRONG_PASSWORD, **self.device_payload(device_id="d2")},
            format="json",
        )
        self.assertEqual(Device.objects.filter(user=self.user, is_revoked=False).count(), 2)

        self.client.post(
            reverse("authentication:password-reset-request"), {"phone_number": self.phone}, format="json"
        )
        code = _RecordingOTPProvider.last_sms_code()

        response = self.client.post(
            reverse("authentication:password-reset-confirm"),
            {"phone_number": self.phone, "code": code, "new_password": OTHER_STRONG_PASSWORD},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)

        self.user.refresh_from_db()
        self.assertTrue(self.user.check_password(OTHER_STRONG_PASSWORD))
        self.assertFalse(self.user.check_password(STRONG_PASSWORD))
        self.assertEqual(Device.objects.filter(user=self.user, is_revoked=False).count(), 0)

    def test_reset_confirm_rejects_wrong_code(self):
        self.client.post(
            reverse("authentication:password-reset-request"), {"phone_number": self.phone}, format="json"
        )
        response = self.client.post(
            reverse("authentication:password-reset-confirm"),
            {"phone_number": self.phone, "code": "000000", "new_password": OTHER_STRONG_PASSWORD},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_reset_confirm_rejects_weak_new_password(self):
        self.client.post(
            reverse("authentication:password-reset-request"), {"phone_number": self.phone}, format="json"
        )
        code = _RecordingOTPProvider.last_sms_code()
        response = self.client.post(
            reverse("authentication:password-reset-confirm"),
            {"phone_number": self.phone, "code": code, "new_password": WEAK_PASSWORD},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)


class PasswordChangeTests(AuthTestCase):
    def setUp(self):
        super().setUp()
        self.phone = "+23276100601"
        self.user = User.objects.create_user(phone_number=self.phone, password=STRONG_PASSWORD)
        self.user.phone_verified = True
        self.user.save(update_fields=["phone_verified"])

        self.access = __import__(
            "apps.authentication.services", fromlist=["issue_tokens_for_device"]
        ).issue_tokens_for_device(user=self.user, device_id="fixture", platform="web")[0]

    def test_password_change_success(self):
        response = self.client.post(
            reverse("authentication:password-change"),
            {"current_password": STRONG_PASSWORD, "new_password": OTHER_STRONG_PASSWORD},
            format="json",
            HTTP_AUTHORIZATION=f"Bearer {self.access}",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.user.refresh_from_db()
        self.assertTrue(self.user.check_password(OTHER_STRONG_PASSWORD))

    def test_password_change_rejects_wrong_current_password(self):
        response = self.client.post(
            reverse("authentication:password-change"),
            {"current_password": "TotallyWrong1!", "new_password": OTHER_STRONG_PASSWORD},
            format="json",
            HTTP_AUTHORIZATION=f"Bearer {self.access}",
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.user.refresh_from_db()
        self.assertTrue(self.user.check_password(STRONG_PASSWORD))

    def test_password_change_requires_authentication(self):
        response = self.client.post(
            reverse("authentication:password-change"),
            {"current_password": STRONG_PASSWORD, "new_password": OTHER_STRONG_PASSWORD},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)


# ---------------------------------------------------------------------------
# Current user (/me/)
# ---------------------------------------------------------------------------
class MeEndpointTests(AuthTestCase):
    def test_me_returns_current_user_without_password(self):
        user = User.objects.create_user(phone_number="+23276100701", password=STRONG_PASSWORD)

        access = __import__(
            "apps.authentication.services", fromlist=["issue_tokens_for_device"]
        ).issue_tokens_for_device(user=user, device_id="fixture", platform="web")[0]
        response = self.client.get(reverse("authentication:me"), HTTP_AUTHORIZATION=f"Bearer {access}")
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertNotIn("password", response.data)
        self.assertEqual(response.data["phone_number"], "+23276100701")

    def test_me_requires_authentication(self):
        response = self.client.get(reverse("authentication:me"))
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)


# ---------------------------------------------------------------------------
# Device / session management (US-2.4)
# ---------------------------------------------------------------------------
class DeviceManagementTests(AuthTestCase):
    def setUp(self):
        super().setUp()
        self.phone = "+23276100801"
        self.user = User.objects.create_user(phone_number=self.phone, password=STRONG_PASSWORD)
        self.user.phone_verified = True
        self.user.save(update_fields=["phone_verified"])

        login = self.client.post(
            reverse("authentication:password-login"),
            {"phone_number": self.phone, "password": STRONG_PASSWORD, **self.device_payload(device_id="d-1")},
            format="json",
        )
        self.access = login.data["access"]
        self.client.post(
            reverse("authentication:password-login"),
            {"phone_number": self.phone, "password": STRONG_PASSWORD, **self.device_payload(device_id="d-2")},
            format="json",
        )

    def test_device_list_returns_all_active_sessions_with_current_flag(self):
        response = self.client.get(
            reverse("authentication:device-list") + "?device_id=d-1",
            HTTP_AUTHORIZATION=f"Bearer {self.access}",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(len(response.data), 2)
        current_flags = {d["device_id"]: d["is_current"] for d in response.data}
        self.assertTrue(current_flags["d-1"])
        self.assertFalse(current_flags["d-2"])

    def test_device_revoke_marks_device_revoked_and_blacklists_its_token(self):
        device2 = Device.objects.get(user=self.user, device_id="d-2")
        response = self.client.delete(
            reverse("authentication:device-revoke", args=[device2.id]),
            HTTP_AUTHORIZATION=f"Bearer {self.access}",
        )
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)
        device2.refresh_from_db()
        self.assertTrue(device2.is_revoked)

    def test_device_revoke_of_nonexistent_device_returns_404(self):
        import uuid

        response = self.client.delete(
            reverse("authentication:device-revoke", args=[uuid.uuid4()]),
            HTTP_AUTHORIZATION=f"Bearer {self.access}",
        )
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

    def test_device_management_requires_authentication(self):
        response = self.client.get(reverse("authentication:device-list"))
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)


# ---------------------------------------------------------------------------
# Account activation/deactivation
# ---------------------------------------------------------------------------
class AccountDeactivationTests(AuthTestCase):
    def setUp(self):
        super().setUp()
        self.phone = "+23276100901"
        self.user = User.objects.create_user(phone_number=self.phone, password=STRONG_PASSWORD)
        self.user.phone_verified = True
        self.user.save(update_fields=["phone_verified"])

        login = self.client.post(
            reverse("authentication:password-login"),
            {"phone_number": self.phone, "password": STRONG_PASSWORD, **self.device_payload()},
            format="json",
        )
        self.access = login.data["access"]

    def test_deactivate_requires_correct_password(self):
        response = self.client.post(
            reverse("authentication:account-deactivate"),
            {"password": "WrongPassword1!"},
            format="json",
            HTTP_AUTHORIZATION=f"Bearer {self.access}",
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.user.refresh_from_db()
        self.assertTrue(self.user.is_active)

    def test_deactivate_success_revokes_all_devices(self):
        response = self.client.post(
            reverse("authentication:account-deactivate"),
            {"password": STRONG_PASSWORD},
            format="json",
            HTTP_AUTHORIZATION=f"Bearer {self.access}",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.user.refresh_from_db()
        self.assertFalse(self.user.is_active)
        self.assertEqual(Device.objects.filter(user=self.user, is_revoked=False).count(), 0)

    def test_deactivated_user_cannot_login_via_password(self):
        self.client.post(
            reverse("authentication:account-deactivate"),
            {"password": STRONG_PASSWORD},
            format="json",
            HTTP_AUTHORIZATION=f"Bearer {self.access}",
        )
        response = self.client.post(
            reverse("authentication:password-login"),
            {"phone_number": self.phone, "password": STRONG_PASSWORD, **self.device_payload()},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

    def test_reactivate_request_and_confirm_restores_access(self):
        self.client.post(
            reverse("authentication:account-deactivate"),
            {"password": STRONG_PASSWORD},
            format="json",
            HTTP_AUTHORIZATION=f"Bearer {self.access}",
        )

        req = self.client.post(
            reverse("authentication:account-reactivate-request"), {"phone_number": self.phone}, format="json"
        )
        self.assertEqual(req.status_code, status.HTTP_200_OK)
        code = _RecordingOTPProvider.last_sms_code()

        confirm = self.client.post(
            reverse("authentication:account-reactivate-confirm"),
            {"phone_number": self.phone, "code": code, **self.device_payload()},
            format="json",
        )
        self.assertEqual(confirm.status_code, status.HTTP_200_OK)
        self.assertIn("access", confirm.data)

        self.user.refresh_from_db()
        self.assertTrue(self.user.is_active)

    def test_reactivate_request_no_enumeration_for_active_account(self):
        # An already-active account should get the same generic response
        # as a deactivated one (no confirmation of account state).
        response = self.client.post(
            reverse("authentication:account-reactivate-request"), {"phone_number": self.phone}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertFalse(
            OTPCode.objects.filter(phone_number=self.phone, purpose=OTPPurpose.REACTIVATION).exists()
        )


# ---------------------------------------------------------------------------
# Rate limiting (security requirement)
# ---------------------------------------------------------------------------
class ThrottlingTests(AuthTestCase):
    def test_login_throttled_after_max_attempts_per_15_minutes(self):
        phone = "+23276101001"
        User.objects.create_user(phone_number=phone, password=STRONG_PASSWORD)
        url = reverse("authentication:password-login")
        payload = {"phone_number": phone, "password": "WrongPassword1!", **self.device_payload()}

        responses = [self.client.post(url, payload, format="json") for _ in range(6)]
        # settings.REST_FRAMEWORK DEFAULT_THROTTLE_RATES["login"] = "5/15min"
        statuses = [r.status_code for r in responses]
        self.assertIn(status.HTTP_429_TOO_MANY_REQUESTS, statuses)
        self.assertEqual(statuses[:5].count(status.HTTP_429_TOO_MANY_REQUESTS), 0)
        self.assertEqual(statuses[5], status.HTTP_429_TOO_MANY_REQUESTS)

    # The OTP resend cooldown (settings.OTP_RESEND_COOLDOWN_SECONDS,
    # applied in services.issue_otp) also returns 429 - independently of
    # the DRF-level scoped throttle under test here - so it's disabled
    # via override_settings for these tests to isolate the throttle
    # behavior specifically (the cooldown itself has its own dedicated
    # coverage in OTPServiceUnitTests).
    @override_settings(OTP_RESEND_COOLDOWN_SECONDS=0)
    def test_otp_request_throttled_after_max_per_hour_per_destination(self):
        phone = "+23276101002"
        url = reverse("authentication:register-request")
        # settings.REST_FRAMEWORK DEFAULT_THROTTLE_RATES["otp_request"] = "3/hour"
        responses = [self.client.post(url, {"phone_number": phone}, format="json") for _ in range(4)]
        statuses = [r.status_code for r in responses]
        self.assertEqual(statuses[:3].count(status.HTTP_429_TOO_MANY_REQUESTS), 0)
        self.assertEqual(statuses[3], status.HTTP_429_TOO_MANY_REQUESTS)

    @override_settings(OTP_RESEND_COOLDOWN_SECONDS=0)
    def test_otp_request_throttling_is_scoped_per_destination_not_global(self):
        url = reverse("authentication:register-request")
        # Exhaust the throttle for one phone number...
        for _ in range(3):
            self.client.post(url, {"phone_number": "+23276101003"}, format="json")
        exhausted = self.client.post(url, {"phone_number": "+23276101003"}, format="json")
        self.assertEqual(exhausted.status_code, status.HTTP_429_TOO_MANY_REQUESTS)

        # ...a different phone number should be unaffected.
        other = self.client.post(url, {"phone_number": "+23276101004"}, format="json")
        self.assertEqual(other.status_code, status.HTTP_200_OK)

    @override_settings(OTP_RESEND_COOLDOWN_SECONDS=0)
    def test_password_reset_request_throttled_after_max_per_hour(self):
        phone = "+23276101005"
        User.objects.create_user(phone_number=phone, password=STRONG_PASSWORD)
        url = reverse("authentication:password-reset-request")
        # DEFAULT_THROTTLE_RATES["password_reset_request"] = "3/hour"
        responses = [self.client.post(url, {"phone_number": phone}, format="json") for _ in range(4)]
        statuses = [r.status_code for r in responses]
        self.assertEqual(statuses[:3].count(status.HTTP_429_TOO_MANY_REQUESTS), 0)
        self.assertEqual(statuses[3], status.HTTP_429_TOO_MANY_REQUESTS)


# ---------------------------------------------------------------------------
# Input validation (security requirement)
# ---------------------------------------------------------------------------
class InputValidationTests(AuthTestCase):
    def test_e164_phone_validator_rejects_common_bad_formats(self):
        url = reverse("authentication:register-request")
        bad_numbers = ["0771234567", "23276123456", "+0771234567", "not-a-phone", ""]
        for bad in bad_numbers:
            response = self.client.post(url, {"phone_number": bad}, format="json")
            self.assertEqual(
                response.status_code, status.HTTP_400_BAD_REQUEST, msg=f"expected rejection for {bad!r}"
            )

    def test_email_field_rejects_malformed_email(self):
        url = reverse("authentication:email-otp-login-request")
        response = self.client.post(url, {"email": "not-an-email"}, format="json")
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_missing_required_device_fields_rejected(self):
        phone = "+23276101101"
        User.objects.create_user(phone_number=phone, password=STRONG_PASSWORD)
        response = self.client.post(
            reverse("authentication:password-login"),
            {"phone_number": phone, "password": STRONG_PASSWORD},  # no device_id/platform
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_invalid_platform_choice_rejected(self):
        phone = "+23276101102"
        User.objects.create_user(phone_number=phone, password=STRONG_PASSWORD)
        response = self.client.post(
            reverse("authentication:password-login"),
            {
                "phone_number": phone,
                "password": STRONG_PASSWORD,
                "device_id": "d1",
                "platform": "blackberry",
            },
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)


# ---------------------------------------------------------------------------
# OTP service-layer unit tests (business logic, independent of views)
# ---------------------------------------------------------------------------
class OTPServiceUnitTests(AuthTestCase):
    @override_settings(OTP_RESEND_COOLDOWN_SECONDS=0)
    def test_issue_otp_invalidates_previous_unused_code_for_same_destination(self):
        from .services import issue_otp

        first = issue_otp(purpose=OTPPurpose.LOGIN, phone_number="+23276101201")
        first_id = first.id
        issue_otp(purpose=OTPPurpose.LOGIN, phone_number="+23276101201")

        first.refresh_from_db()
        self.assertTrue(first.is_used)
        self.assertEqual(OTPCode.objects.get(id=first_id).is_used, True)

    def test_issue_otp_enforces_resend_cooldown(self):
        from .services import OTPRequestError, issue_otp

        issue_otp(purpose=OTPPurpose.LOGIN, phone_number="+23276101202")
        with self.assertRaises(OTPRequestError):
            issue_otp(purpose=OTPPurpose.LOGIN, phone_number="+23276101202")

    def test_otp_code_never_stores_plaintext(self):
        from .services import issue_otp

        otp = issue_otp(purpose=OTPPurpose.LOGIN, phone_number="+23276101203")
        code = _RecordingOTPProvider.last_sms_code()
        self.assertNotEqual(otp.code_hash, code)
        self.assertNotIn(code, otp.code_hash)
        self.assertTrue(otp.check_code(code))
        self.assertFalse(otp.check_code("000000"))


@override_settings(EMAIL_OTP_ENABLED=True)
class EmailRecoveryTests(AuthTestCase):
    def setUp(self):
        super().setUp()
        self.user = User.objects.create_user(email="recover@example.invalid", password=STRONG_PASSWORD)
        self.user.email_verified = True
        self.user.save(update_fields=["email_verified"])
        self.request_url = reverse("authentication:email-password-reset-request")
        self.confirm_url = reverse("authentication:email-password-reset-confirm")

    def test_reset_revokes_devices_and_code_is_single_use(self):
        from .services import issue_tokens_for_device

        issue_tokens_for_device(user=self.user, device_id="email-reset-test", platform="android")
        self.assertEqual(self.client.post(self.request_url, {"email": self.user.email}).status_code, 200)
        code = _RecordingOTPProvider.sent_email[-1][1]
        payload = {"email": self.user.email, "code": code, "new_password": OTHER_STRONG_PASSWORD}
        self.assertEqual(self.client.post(self.confirm_url, payload).status_code, 200)
        self.user.refresh_from_db()
        self.assertTrue(self.user.check_password(OTHER_STRONG_PASSWORD))
        self.assertFalse(self.user.devices.filter(is_revoked=False).exists())
        self.assertEqual(self.client.post(self.confirm_url, payload).status_code, 400)

    def test_unknown_and_unverified_addresses_do_not_disclose_account_state(self):
        self.user.email_verified = False
        self.user.save(update_fields=["email_verified"])
        known = self.client.post(self.request_url, {"email": self.user.email})
        unknown = self.client.post(self.request_url, {"email": "unknown@example.invalid"})
        self.assertEqual(known.data, unknown.data)
        self.assertFalse(_RecordingOTPProvider.sent_email)

    @override_settings(EMAIL_OTP_ENABLED=False)
    def test_disabled_delivery_returns_unavailable(self):
        self.assertEqual(self.client.post(self.request_url, {"email": self.user.email}).status_code, 503)

    def test_wrong_code_and_wrong_purpose_cannot_change_password(self):
        self.client.post(self.request_url, {"email": self.user.email})
        code = _RecordingOTPProvider.sent_email[-1][1]
        wrong = "000000" if code != "000000" else "111111"
        payload = {"email": self.user.email, "code": wrong, "new_password": OTHER_STRONG_PASSWORD}
        self.assertEqual(self.client.post(self.confirm_url, payload).status_code, 400)
        otp = OTPCode.objects.get(user=self.user, purpose=OTPPurpose.PASSWORD_RESET)
        self.assertEqual(otp.attempts, 1)
        otp.purpose = OTPPurpose.EMAIL_LOGIN
        otp.save(update_fields=["purpose"])
        payload["code"] = code
        self.assertEqual(self.client.post(self.confirm_url, payload).status_code, 400)
        self.user.refresh_from_db()
        self.assertTrue(self.user.check_password(STRONG_PASSWORD))
