from datetime import date
from unittest.mock import patch
from uuid import uuid4

from django.contrib.auth import get_user_model
from rest_framework.test import APITestCase

from apps.groups.models import Group, Membership
from apps.notifications.models import Notification
from apps.profiles.models import BlockedUser


class BirthdaysTests(APITestCase):
    def setUp(self):
        mock_day = patch("apps.notifications.birthdays.today", return_value=date(2027, 2, 28))
        mock_day.start()
        self.addCleanup(mock_day.stop)
        user = get_user_model()
        self.celebrant = user.objects.create_user(
            phone_number="+23276000601", password="a-valid-test-password"
        )
        self.member = user.objects.create_user(phone_number="+23276000602", password="a-valid-test-password")
        self.outsider = user.objects.create_user(
            phone_number="+23276000603", password="a-valid-test-password"
        )
        self.group = Group.objects.create(owner=self.celebrant, name="Salone community")
        for person, accepted in [(self.celebrant, True), (self.member, True), (self.outsider, False)]:
            Membership.objects.create(group=self.group, user=person, accepted=accepted)
        self.group_path = f"/api/v1/groups/{self.group.pk}/"
        self.settings_path = "/api/v1/profiles/me/birthday/"

    def save_preferences(self, share):
        self.client.force_authenticate(self.celebrant)
        response = self.client.put(
            self.settings_path, {"month": 2, "day": 29, "share_in_groups": share}, format="json"
        )
        self.assertEqual(response.status_code, 200)
        self.assertNotIn("year", response.data)

    def test_private_default_and_opt_in_notification_deduplication(self):
        self.save_preferences(False)
        for path in ("/api/v1/notifications/", "/api/v1/notifications/unread/"):
            self.assertEqual(self.client.get(path).status_code, 200)
        self.assertEqual(Notification.objects.filter(user=self.celebrant, kind="birthday").count(), 1)

        self.client.force_authenticate(self.member)
        self.assertEqual(self.client.get(self.group_path + "birthdays/").data["results"], [])
        self.assertEqual(self.client.get("/api/v1/notifications/unread/").data["count"], 0)
        self.save_preferences(True)
        self.client.force_authenticate(self.member)
        preview = self.client.get(self.group_path + "birthdays/?language=fr").data["results"][0]
        self.assertIn("Joyeux anniversaire", preview["templates"]["warm"])
        for path in ("/api/v1/notifications/", "/api/v1/notifications/unread/"):
            self.assertEqual(self.client.get(path).status_code, 200)
        self.assertEqual(Notification.objects.filter(user=self.member, kind="group_birthday").count(), 1)

        self.client.force_authenticate(self.outsider)
        self.assertEqual(self.client.get(self.group_path + "birthdays/").status_code, 404)
        self.assertEqual(self.client.get("/api/v1/notifications/unread/").data["count"], 0)

        self.save_preferences(False)
        self.client.force_authenticate(self.member)
        self.assertEqual(self.client.get("/api/v1/notifications/unread/").data["count"], 0)

    def test_birthday_mentions_and_repeat_requests(self):
        self.save_preferences(True)
        self.client.force_authenticate(self.member)
        data = {
            "recipient": str(self.celebrant.pk),
            "template": "warm",
            "language": "en",
            "client_id": str(uuid4()),
        }
        path = self.group_path + "birthday-wishes/"
        first = self.client.post(path, data, format="json")
        self.assertEqual(first.status_code, 201)
        self.assertIn(f"@{self.celebrant.profile.username}", first.data["body"])
        self.assertEqual(first.data["birthday_for"], str(self.celebrant.pk))
        self.assertEqual(self.client.post(path, data, format="json").data["id"], first.data["id"])
        self.assertEqual(Notification.objects.filter(user=self.celebrant, kind="mention").count(), 1)

        BlockedUser.objects.create(blocker=self.celebrant, blocked=self.member)
        self.assertEqual(self.client.get(self.group_path + "birthdays/").data["results"], [])
        self.assertEqual(
            self.client.post(path, {**data, "client_id": str(uuid4())}, format="json").status_code, 404
        )

    def test_mute_and_admin_restrictions(self):
        self.save_preferences(True)
        self.group.admins_only_posting = True
        self.group.save()
        Membership.objects.filter(group=self.group, user=self.member).update(muted=True)
        self.client.force_authenticate(self.member)
        self.assertEqual(self.client.get("/api/v1/notifications/unread/").data["count"], 0)
        self.assertFalse(self.client.get(self.group_path + "birthdays/").data["can_post"])
        response = self.client.post(
            self.group_path + "birthday-wishes/",
            {
                "recipient": str(self.celebrant.pk),
                "template": "warm",
                "language": "en",
                "client_id": str(uuid4()),
            },
            format="json",
        )
        self.assertEqual(response.status_code, 403)
