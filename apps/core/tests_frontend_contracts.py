from django.contrib.auth import get_user_model
from django.core.cache import cache
from rest_framework.test import APITestCase

from apps.groups.models import Group, Membership
from apps.social.models import Like, Post

User = get_user_model()


class FrontendContractTests(APITestCase):
    def setUp(self):
        cache.clear()
        self.a = User.objects.create_user(phone_number="+23276000801", password="Correct-Horse-42!")
        self.b = User.objects.create_user(phone_number="+23276000802", password="Correct-Horse-42!")
        self.c = User.objects.create_user(phone_number="+23276000803", password="Correct-Horse-42!")
        self.client.force_authenticate(self.b)

    def test_feed_identity_masks_private_fields_and_exposes_viewer_like_state(self):
        p = self.a.profile
        p.bio = "Private bio"
        p.location_text = "Private location"
        p.profile_visibility = "nobody"
        p.save()
        post = Post.objects.create(author=self.a, body="Public", audience="public")
        Like.objects.create(post=post, user=self.b)
        data = self.client.get(f"/api/v1/social/posts/{post.id}/").data
        self.assertTrue(data["liked_by_me"])
        self.assertEqual(data["like_count"], 1)
        self.assertIsNone(data["creator"]["bio"])
        self.assertIsNone(data["creator"]["location_text"])
        self.assertNotIn("phone_number", data["creator"])

    def test_group_members_require_accepted_membership_and_hide_pending_invites(self):
        group = Group.objects.create(owner=self.a, name="Community")
        Membership.objects.create(group=group, user=self.a, accepted=True)
        Membership.objects.create(group=group, user=self.b, accepted=True)
        Membership.objects.create(group=group, user=self.c, accepted=False)
        path = f"/api/v1/groups/{group.id}/members/"
        self.assertEqual(len(self.client.get(path).data["results"]), 2)
        self.client.force_authenticate(self.c)
        self.assertEqual(self.client.get(path).status_code, 404)
        self.client.force_authenticate(self.a)
        self.assertEqual(len(self.client.get(path).data["results"]), 3)

    def test_account_capabilities_do_not_grant_normal_users_staff_actions(self):
        capabilities = self.client.get("/api/v1/auth/me/").data["capabilities"]
        self.assertFalse(any(capabilities.values()))
        self.assertEqual(self.client.get("/api/v1/administration/moderation/").status_code, 403)

    def test_transfer_capability_defaults_disabled(self):
        with self.settings(WALLET_TRANSFERS_ENABLED=False):
            self.assertFalse(self.client.get("/api/v1/wallets/capabilities/").data["transfers_enabled"])
