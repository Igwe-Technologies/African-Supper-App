from datetime import timedelta
from uuid import uuid4

from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.urls import reverse
from django.utils import timezone
from rest_framework.test import APITestCase

from .models import Device

User = get_user_model()
PASSWORD = "Ocean-Breeze-33!"


class SignupReliabilityTests(APITestCase):
    def setUp(self):
        cache.clear()
        self.addCleanup(cache.clear)

    def signup_details(self, field, value):
        return {
            field: value,
            "password": PASSWORD,
            "device_id": str(uuid4()),
            "request_id": str(uuid4()),
            "platform": "android",
        }

    def test_email_and_phone_recover_a_lost_signup_response(self):
        for route, field, value in (
            ("email-register", "email", "new-client@example.test"),
            ("phone-password-register", "phone_number", "+23276393920"),
        ):
            with self.subTest(route=route):
                url = reverse("authentication:" + route)
                data = self.signup_details(field, value)
                first = self.client.post(url, data, format="json")
                self.assertEqual(first.status_code, 201, first.data)
                second = self.client.post(url, data, format="json")
                self.assertEqual(second.status_code, 201, second.data)
                self.assertEqual(first.data["user"]["id"], second.data["user"]["id"])
                self.assertEqual(first.data["refresh"], second.data["refresh"])
                self.assertIsInstance(second.data["user"]["capabilities"], dict)
                self.assertEqual(User.objects.filter(**{field: value}).count(), 1)
                device = Device.objects.get(device_id=data["device_id"])
                self.assertNotIn(data["request_id"], device.signup_retry_key_hash)
                self.assertEqual(
                    self.client.post(url, {**data, "device_id": "other-device"}, format="json").status_code,
                    400,
                )
                self.assertEqual(
                    self.client.post(url, {**data, "password": "IncorrectNew-7!"}, format="json").status_code,
                    400,
                )
                self.assertEqual(
                    self.client.post(url, {**data, "request_id": str(uuid4())}, format="json").status_code,
                    400,
                )

    def test_startup_refresh_replays_and_carries_user_snapshot(self):
        url = reverse("authentication:email-register")
        data = self.signup_details("email", "open-later@example.test")
        registered = self.client.post(url, data, format="json")
        self.assertEqual(registered.status_code, 201, registered.data)
        refresh_request = {
            "refresh": registered.data["refresh"],
            "request_id": str(uuid4()),
            "include_user": True,
        }
        refresh_url = reverse("authentication:token-refresh")
        first = self.client.post(refresh_url, refresh_request, format="json")
        second = self.client.post(refresh_url, refresh_request, format="json")
        self.assertEqual(first.status_code, 200, first.data)
        self.assertEqual(first.data["refresh"], second.data["refresh"])
        self.assertEqual(first.data["user"]["id"], registered.data["user"]["id"])
        self.assertIsInstance(second.data["user"]["capabilities"], dict)
        self.assertEqual(self.client.post(url, data, format="json").status_code, 400)

    def test_expired_signup_receipt_is_rejected(self):
        url = reverse("authentication:email-register")
        data = self.signup_details("email", "expired@example.test")
        self.assertEqual(self.client.post(url, data, format="json").status_code, 201)
        Device.objects.filter(device_id=data["device_id"]).update(
            signup_retry_until=timezone.now() - timedelta(seconds=1)
        )
        self.assertEqual(self.client.post(url, data, format="json").status_code, 400)

    def test_new_passwords_identify_each_missing_requirement_and_old_passwords_still_work(self):
        register_url = reverse("authentication:email-register")
        cases = [
            ("No.1abc", "10 characters"),
            ("lowercase-123", "uppercase"),
            ("UPPERCASE-123", "lowercase"),
            ("NoNumbersHere!", "number"),
            ("NoSymbol123", "symbol"),
        ]
        for index, (password, missing) in enumerate(cases):
            data = self.signup_details("email", f"rule{index}@example.test")
            result = self.client.post(register_url, {**data, "password": password}, format="json")
            self.assertEqual(result.status_code, 400)
            self.assertIn(missing, str(result.data["errors"]["password"]))
        data = self.signup_details("email", "legacy@example.test")
        legacy = "legacy password"
        User.objects.create_user(email=data["email"], password=legacy)
        login = self.client.post(
            reverse("authentication:email-password-login"), {**data, "password": legacy}, format="json"
        )
        self.assertEqual(login.status_code, 200, login.data)
