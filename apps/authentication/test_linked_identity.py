from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.urls import reverse
from rest_framework.test import APITestCase

User = get_user_model()
PASSWORD = "Testing-Strong-Password-928!"


class LinkedIdentityTests(APITestCase):
    def setUp(self):
        cache.clear()
        self.addCleanup(cache.clear)
        self.user = User.objects.create_user(email="owner@example.com", password=PASSWORD)
        self.client.force_authenticate(self.user)
        self.url = reverse("authentication:linked-identities")

    def test_link_phone_then_login_with_same_account(self):
        response = self.client.post(
            self.url, {"phone_number": "+232 76-123456", "current_password": PASSWORD}
        )
        self.assertEqual(response.status_code, 200)
        self.user.refresh_from_db()
        self.assertEqual(self.user.phone_number, "+23276123456")
        self.assertFalse(self.user.phone_verified)
        self.assertFalse(self.user.profile.discoverable_by_phone)
        self.client.force_authenticate(None)
        response = self.client.post(
            reverse("authentication:password-login"),
            {
                "phone_number": "00232 76 123456",
                "password": PASSWORD,
                "device_id": "phone-test",
                "platform": "web",
            },
        )
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data["user"]["id"], str(self.user.id))

    def test_phone_account_can_link_email_and_login(self):
        phone = User.objects.create_user(phone_number="+23276111111", password=PASSWORD)
        self.client.force_authenticate(phone)
        response = self.client.post(self.url, {"email": "Linked@Example.com", "current_password": PASSWORD})
        self.assertEqual(response.status_code, 200)
        self.assertFalse(response.data["email_verified"])
        self.client.force_authenticate(None)
        response = self.client.post(
            reverse("authentication:email-password-login"),
            {
                "email": "LINKED@example.com",
                "password": PASSWORD,
                "device_id": "email-test",
                "platform": "web",
            },
        )
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data["user"]["id"], str(phone.id))

    def test_wrong_password_does_not_link(self):
        self.assertEqual(
            self.client.post(
                self.url, {"phone_number": "+23276123456", "current_password": "wrong"}
            ).status_code,
            400,
        )
        self.user.refresh_from_db()
        self.assertIsNone(self.user.phone_number)

    def test_cannot_take_another_accounts_number(self):
        other = User.objects.create_user(phone_number="+23276123456", password=PASSWORD)
        self.assertEqual(
            self.client.post(
                self.url, {"phone_number": other.phone_number, "current_password": PASSWORD}
            ).status_code,
            400,
        )
        self.user.refresh_from_db()
        self.assertIsNone(self.user.phone_number)

    def test_cannot_replace_existing_email_or_partially_link(self):
        self.assertEqual(
            self.client.post(
                self.url,
                {
                    "phone_number": "+23276123456",
                    "email": "replacement@example.com",
                    "current_password": PASSWORD,
                },
            ).status_code,
            400,
        )
        self.user.refresh_from_db()
        self.assertIsNone(self.user.phone_number)
        self.assertEqual(self.user.email, "owner@example.com")

    def test_link_requires_authentication(self):
        self.client.force_authenticate(None)
        self.assertEqual(
            self.client.post(
                self.url, {"phone_number": "+23276123456", "current_password": PASSWORD}
            ).status_code,
            401,
        )

    def test_phone_signup_without_otp(self):
        self.client.force_authenticate(None)
        payload = {
            "phone_number": "+232 76 222222",
            "password": PASSWORD,
            "display_name": "Phone user",
            "device_id": "new-phone",
            "platform": "web",
        }
        response = self.client.post(reverse("authentication:phone-password-register"), payload)
        self.assertEqual(response.status_code, 201)
        self.assertFalse(response.data["user"]["phone_verified"])
        self.assertEqual(response.data["user"]["phone_number"], "+23276222222")
        self.assertIn("access", response.data)
        self.assertEqual(
            self.client.post(reverse("authentication:phone-password-register"), payload).status_code, 400
        )

    def test_invalid_phone_and_weak_password_rejected(self):
        self.client.force_authenticate(None)
        response = self.client.post(
            reverse("authentication:phone-password-register"),
            {
                "phone_number": "076123456",
                "password": "123",
                "display_name": "Invalid",
                "device_id": "test",
                "platform": "web",
            },
        )
        self.assertEqual(response.status_code, 400)

    def test_saved_contacts_match_only_discoverable_and_messageable_users(self):
        phone = "+23276456789"
        target = User.objects.create_user(phone_number=phone, password=PASSWORD)
        target.profile.discoverable_by_phone = True
        target.profile.save(update_fields=["discoverable_by_phone"])
        path = "/api/v1/profiles/phone-matches/"
        numbers = {"phone_numbers": [phone, phone, "+23276400000"]}
        result = self.client.post(path, numbers, format="json")
        self.assertEqual(result.status_code, 200)
        self.assertEqual(len(result.data["results"]), 1)
        self.assertNotIn("phone_number", result.data["results"][0])
        self.assertEqual(result.data["results"][0]["user_id"], str(target.id))
        self.assertIn("no-store", result["Cache-Control"])

        for field, value in (("message_permission", "nobody"), ("discoverable_by_phone", False)):
            setattr(target.profile, field, value)
            target.profile.save(update_fields=["message_permission", "discoverable_by_phone"])
            self.assertEqual(self.client.post(path, numbers, format="json").data["results"], [])
            target.profile.message_permission = "everyone"
        self.assertEqual(
            self.client.post(path, {"phone_numbers": [phone] * 151}, format="json").status_code, 400
        )

    def test_search_phone_requires_opt_in_and_never_returns_email(self):
        target = User.objects.create_user(phone_number="+23276333333", password=PASSWORD)
        url = "/api/v1/profiles/search/"
        self.assertEqual(self.client.get(url, {"q": target.phone_number}).data["count"], 0)
        target.profile.discoverable_by_phone = True
        target.profile.save(update_fields=["discoverable_by_phone"])
        response = self.client.get(url, {"q": "+232 76 333333"})
        self.assertEqual(response.data["count"], 1)
        self.assertNotIn("phone_number", response.data["results"][0])
        self.assertNotIn("email", response.data["results"][0])
        self.assertEqual(self.client.get(url, {"q": "+23276"}).status_code, 400)
        target.is_active = False
        target.save(update_fields=["is_active"])
        self.assertEqual(self.client.get(url, {"q": target.phone_number}).data["count"], 0)

    def test_blocked_user_cannot_find_linked_number(self):
        from apps.profiles.models import BlockedUser

        target = User.objects.create_user(phone_number="+23276444444", password=PASSWORD)
        target.profile.discoverable_by_phone = True
        target.profile.save(update_fields=["discoverable_by_phone"])
        BlockedUser.objects.create(blocker=target, blocked=self.user)
        self.assertEqual(
            self.client.get("/api/v1/profiles/search/", {"q": target.phone_number}).data["count"], 0
        )
