from django.contrib.auth import get_user_model
from django.core.cache import cache
from rest_framework.test import APITestCase

from apps.groups.messages import notify_group_members
from apps.groups.models import Group, GroupMessage, Membership
from apps.profiles.models import BlockedUser


class GroupListPreviewTests(APITestCase):
    def test_latest_visible_preview_and_unread_count_remain_members_only(self):
        cache.clear()
        user = get_user_model()
        owner = user.objects.create_user(phone_number="+23276000225", password="Sample-password-179!")
        viewer = user.objects.create_user(phone_number="+23276000226", password="Sample-password-179!")
        blocked = user.objects.create_user(phone_number="+23276000227", password="Sample-password-179!")
        outsider = user.objects.create_user(phone_number="+23276000228", password="Sample-password-179!")
        group = Group.objects.create(name="Local meetup", owner=owner)
        for member in (owner, viewer, blocked):
            Membership.objects.create(group=group, user=member, accepted=True)
        public_to_members = GroupMessage.objects.create(group=group, author=owner, body="Visible message")
        notify_group_members(public_to_members)
        hidden = GroupMessage.objects.create(group=group, author=blocked, body="Hidden message")
        notify_group_members(hidden)
        BlockedUser.objects.create(blocker=viewer, blocked=blocked)
        self.client.force_authenticate(viewer)

        data = self.client.get("/api/v1/groups/").data["results"][0]
        self.assertEqual(data["last_message"]["body"], "Visible message")
        self.assertEqual(data["unread_count"], 1)
        self.assertIsNotNone(data["last_message_at"])
        self.assertEqual(data["last_message"]["creator"]["username"], owner.profile.username)

        self.client.force_authenticate(outsider)
        self.assertEqual(self.client.get("/api/v1/groups/").data["count"], 0)
        self.assertEqual(self.client.get(f"/api/v1/groups/{group.pk}/messages/?media=voice").status_code, 404)
