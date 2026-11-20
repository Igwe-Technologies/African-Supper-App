"""Regression coverage for email launch, consensual reminders and family boundaries."""

from datetime import timedelta

from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.test import override_settings
from django.utils import timezone
from rest_framework.test import APITestCase

from apps.authentication.models import OTPCode
from apps.messaging.models import Conversation
from apps.notifications.models import Reminder
from apps.profiles.family import communication_allowed, family_allows
from apps.profiles.models import FamilyLink

PASSWORD = "Launch-Strong-Password-72!"


@override_settings(PHONE_OTP_ENABLED=False, EMAIL_OTP_ENABLED=False)
class LaunchTests(APITestCase):
    def setUp(self):
        cache.clear()
        self.a, self.b, self.c = [
            get_user_model().objects.create_user(email=f"launch{i}@example.test", password=PASSWORD)
            for i in range(3)
        ]
        for i, user in enumerate([self.a, self.b, self.c]):
            user.profile.username = f"launch{i}"
            user.profile.save()
        self.client.force_authenticate(self.a)

    def test_signup_without_phone_or_otp_and_case_insensitive_login(self):
        self.client.force_authenticate(None)
        data = {
            "email": "New@Example.test",
            "password": PASSWORD,
            "display_name": "New member",
            "device_id": "launch",
            "platform": "android",
        }
        r = self.client.post("/api/v1/auth/email/register/", data, format="json")
        self.assertEqual(r.status_code, 201, r.data)
        user = get_user_model().objects.get(email="new@example.test")
        self.assertIsNone(user.phone_number)
        self.assertFalse(user.email_verified)
        self.assertFalse(OTPCode.objects.exists())
        self.assertEqual(self.client.post("/api/v1/auth/email/login/", data, format="json").status_code, 200)
        self.assertEqual(
            self.client.post("/api/v1/auth/email/register/", data, format="json").status_code, 400
        )

    def test_signup_can_skip_names_and_get_an_opaque_username(self):
        self.client.force_authenticate(None)
        response = self.client.post(
            "/api/v1/auth/email/register/",
            {
                "email": "skip-names@example.test",
                "password": PASSWORD,
                "device_id": "launch",
                "platform": "android",
            },
            format="json",
        )
        self.assertEqual(response.status_code, 201, response.data)
        profile = get_user_model().objects.get(email="skip-names@example.test").profile
        self.assertEqual(profile.display_name, "")
        self.assertRegex(profile.username, r"^user[a-f0-9]{12}$")

    def test_weak_password_rejected(self):
        self.client.force_authenticate(None)
        r = self.client.post(
            "/api/v1/auth/email/register/",
            {
                "email": "weak@example.test",
                "password": "123",
                "display_name": "Weak",
                "device_id": "launch",
                "platform": "android",
            },
            format="json",
        )
        self.assertEqual(r.status_code, 400)

    def test_email_account_deletion_requires_password(self):
        self.assertEqual(
            self.client.post("/api/v1/privacy/deletion/", {"password": "wrong"}, format="json").status_code,
            400,
        )
        self.a.refresh_from_db()
        self.assertTrue(self.a.is_active)
        self.assertEqual(
            self.client.post("/api/v1/privacy/deletion/", {"password": PASSWORD}, format="json").status_code,
            202,
        )
        self.a.refresh_from_db()
        self.assertFalse(self.a.is_active)

    def test_shared_reminder_acceptance_idempotency_and_cancel(self):
        chat = Conversation.get_or_create_direct(self.a.id, self.b.id)
        r = self.client.post(
            "/api/v1/shared-reminders/",
            {
                "title": "Meet",
                "due_at": (timezone.now() + timedelta(hours=1)).isoformat(),
                "target_type": "chat",
                "target_id": str(chat.id),
            },
            format="json",
        )
        self.assertEqual(r.status_code, 201, r.data)
        url = f"/api/v1/shared-reminders/{r.data['id']}/"
        self.assertEqual(Reminder.objects.filter(user=self.b).count(), 0)
        self.client.force_authenticate(self.c)
        self.assertEqual(self.client.get(url).status_code, 404)
        self.client.force_authenticate(self.b)
        self.assertEqual(self.client.delete(url).status_code, 403)
        for _ in range(2):
            self.assertEqual(
                self.client.post(url + "respond/", {"accept": True}, format="json").status_code, 200
            )
        self.assertEqual(Reminder.objects.filter(user=self.b).count(), 1)
        self.client.force_authenticate(self.a)
        self.assertEqual(self.client.delete(url).status_code, 204)
        self.assertFalse(Reminder.objects.exists())

    def test_family_controls_require_acceptance_and_allow_unlink(self):
        r = self.client.post("/api/v1/family/", {"username": "launch1"}, format="json")
        self.assertEqual(r.status_code, 201, r.data)
        url = f"/api/v1/family/{r.data['id']}/"
        self.assertTrue(family_allows(self.b.id, "groups_allowed"))
        self.assertEqual(self.client.post(url + "accept/").status_code, 403)
        self.client.force_authenticate(self.c)
        self.assertEqual(self.client.get(url).status_code, 404)
        self.client.force_authenticate(self.b)
        self.assertEqual(self.client.post(url + "accept/").status_code, 200)
        self.assertFalse(family_allows(self.b.id, "groups_allowed"))
        self.assertFalse(communication_allowed(self.b.id, self.c.id))
        self.assertEqual(self.client.patch(url, {"groups_allowed": True}, format="json").status_code, 403)
        self.assertEqual(
            self.client.post("/api/v1/groups/", {"name": "Bypass"}, format="json").status_code, 403
        )
        self.client.force_authenticate(self.a)
        self.assertEqual(self.client.patch(url, {"groups_allowed": True}, format="json").status_code, 200)
        self.assertTrue(family_allows(self.b.id, "groups_allowed"))
        self.client.force_authenticate(self.b)
        self.assertEqual(self.client.delete(url).status_code, 204)
        self.assertFalse(FamilyLink.objects.exists())
        self.assertTrue(communication_allowed(self.b.id, self.c.id))

    def test_group_reminder_excludes_pending_members_and_rechecks_membership(self):
        from apps.groups.models import Group, Membership
        from apps.notifications.models import ReminderInvitation

        group = Group.objects.create(owner=self.a, name="Family group")
        Membership.objects.create(group=group, user=self.a, accepted=True)
        member = Membership.objects.create(group=group, user=self.b, accepted=True)
        Membership.objects.create(group=group, user=self.c, accepted=False)
        r = self.client.post(
            "/api/v1/shared-reminders/",
            {
                "title": "Group call",
                "due_at": (timezone.now() + timedelta(hours=1)).isoformat(),
                "target_type": "group",
                "target_id": str(group.id),
            },
            format="json",
        )
        self.assertEqual(r.status_code, 201, r.data)
        self.assertFalse(ReminderInvitation.objects.filter(user=self.c).exists())
        member.delete()
        self.client.force_authenticate(self.b)
        self.assertEqual(
            self.client.post(
                f"/api/v1/shared-reminders/{r.data['id']}/respond/", {"accept": True}, format="json"
            ).status_code,
            400,
        )
        self.assertFalse(Reminder.objects.filter(user=self.b).exists())

    def test_disabled_otp_and_missing_phone_fail_without_server_error(self):
        from apps.authentication.models import OTPPurpose
        from apps.authentication.services import OTPRequestError, OTPVerificationError, issue_otp, verify_otp

        with self.assertRaises(OTPRequestError):
            issue_otp(purpose=OTPPurpose.LOGIN, phone_number="+232760000001")
        with self.assertRaises(OTPVerificationError):
            verify_otp(purpose=OTPPurpose.LOGIN, code="123456", phone_number="+232760000001")
        self.assertEqual(self.client.post("/api/v1/privacy/deletion/code/").status_code, 400)
        self.assertEqual(
            self.client.post("/api/v1/privacy/deletion/", {"code": "123456"}, format="json").status_code, 400
        )
