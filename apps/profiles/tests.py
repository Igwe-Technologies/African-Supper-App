"""Automated tests for apps.profiles (Sprint 3 / Epic 3).

Covers: profile auto-creation + username generation, own-profile
get/update, username change + availability check, avatar upload
validation, presence heartbeat, public profile viewing with privacy
masking (everyone/contacts/nobody for all four privacy surfaces),
username-based discovery, search (with blocked-user exclusion), and
block/unblock (including the "blocking removes contact" side effect
and the "block overrides privacy" rule).
"""

import io

from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.urls import reverse
from PIL import Image
from rest_framework import status
from rest_framework.test import APITestCase

from apps.contacts.models import Contact

from .models import BlockedUser, PrivacyLevel, Profile

User = get_user_model()


def _make_user(phone, **extra):
    return User.objects.create_user(phone_number=phone, password="Correct-Horse-42!", **extra)


def _png_bytes():
    buf = io.BytesIO()
    Image.new("RGB", (10, 10), color="red").save(buf, format="PNG")
    buf.seek(0)
    return buf


class ProfileTestCase(APITestCase):
    def setUp(self):
        super().setUp()
        cache.clear()
        self.addCleanup(cache.clear)


# ---------------------------------------------------------------------------
# Auto-creation + username generation
# ---------------------------------------------------------------------------
class ProfileAutoCreationTests(ProfileTestCase):
    def test_profile_created_automatically_on_user_creation(self):
        user = _make_user("+23276200001")
        self.assertTrue(Profile.objects.filter(user=user).exists())

    def test_username_is_generated_and_unique(self):
        user1 = _make_user("+23276200002")
        user2 = _make_user("+23276200003")
        self.assertNotEqual(user1.profile.username, user2.profile.username)
        self.assertRegex(user1.profile.username, r"^[a-z0-9_]{3,20}$")

    def test_duplicate_phone_tail_still_gets_unique_username(self):
        # Two numbers whose last 8 digits collide by construction would
        # produce the same base username - verify the collision-suffix
        # fallback in generate_unique_username kicks in.
        user1 = _make_user("+23200000001")
        Profile.objects.filter(user=user1).update(username="user00000001")
        user2 = _make_user("+23276000001")  # same last-8-digit tail
        self.assertNotEqual(user2.profile.username, "user00000001")


# ---------------------------------------------------------------------------
# Own profile (US-3.1)
# ---------------------------------------------------------------------------
class MyProfileTests(ProfileTestCase):
    def setUp(self):
        super().setUp()
        self.user = _make_user("+23276200010")
        self.client.force_authenticate(self.user)

    def test_get_my_profile(self):
        response = self.client.get(reverse("profiles:me"))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["username"], self.user.profile.username)
        self.assertIn("phone_number", response.data)

    def test_update_display_name_and_bio(self):
        response = self.client.patch(
            reverse("profiles:me"),
            {"display_name": "Kadiatu S.", "bio": "Selling fabrics in Freetown"},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["display_name"], "Kadiatu S.")
        self.assertEqual(response.data["bio"], "Selling fabrics in Freetown")

    def test_profile_setup_updates_username_and_display_name_together(self):
        response = self.client.patch(
            reverse("profiles:me"),
            {"display_name": "Kadiatu S.", "username": "Kadi_Designs"},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["display_name"], "Kadiatu S.")
        self.assertEqual(response.data["username"], "kadi_designs")

        other = _make_user("+23276200011")
        response = self.client.patch(
            reverse("profiles:me"),
            {"display_name": "Would overwrite name", "username": other.profile.username},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.user.profile.refresh_from_db()
        self.assertEqual(self.user.profile.display_name, "Kadiatu S.")
        self.assertEqual(self.user.profile.username, "kadi_designs")

    def test_update_privacy_fields_via_profile_patch(self):
        response = self.client.patch(
            reverse("profiles:me"), {"profile_visibility": "contacts"}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["profile_visibility"], "contacts")

    def test_requires_authentication(self):
        self.client.force_authenticate(None)
        response = self.client.get(reverse("profiles:me"))
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)


class UsernameTests(ProfileTestCase):
    def setUp(self):
        super().setUp()
        self.user = _make_user("+23276200020")
        self.other = _make_user("+23276200021")
        self.client.force_authenticate(self.user)

    def test_change_username_success(self):
        response = self.client.put(
            reverse("profiles:me-username"), {"username": "kadi_designs"}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["username"], "kadi_designs")

    def test_username_normalized_to_lowercase(self):
        response = self.client.put(
            reverse("profiles:me-username"), {"username": "KadiDesigns"}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["username"], "kadidesigns")

    def test_rejects_invalid_characters(self):
        response = self.client.put(
            reverse("profiles:me-username"), {"username": "kadi designs!"}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_rejects_taken_username(self):
        taken = self.other.profile.username
        response = self.client.put(reverse("profiles:me-username"), {"username": taken}, format="json")
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_keeping_own_username_is_allowed(self):
        own = self.user.profile.username
        response = self.client.put(reverse("profiles:me-username"), {"username": own}, format="json")
        self.assertEqual(response.status_code, status.HTTP_200_OK)

    def test_availability_endpoint(self):
        taken = self.other.profile.username
        response = self.client.get(reverse("profiles:username-available"), {"username": taken})
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertFalse(response.data["available"])

        response = self.client.get(reverse("profiles:username-available"), {"username": "totally_new_handle"})
        self.assertTrue(response.data["available"])


class AvatarTests(ProfileTestCase):
    def setUp(self):
        super().setUp()
        self.user = _make_user("+23276200030")
        self.client.force_authenticate(self.user)

    def test_upload_avatar_success(self):
        image = _png_bytes()
        upload = io.BytesIO(image.read())
        upload.name = "avatar.png"
        response = self.client.post(
            reverse("profiles:me-avatar"),
            {"avatar": upload},
            format="multipart",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIsNotNone(response.data["avatar_url"])

    def test_upload_rejects_missing_file(self):
        response = self.client.post(reverse("profiles:me-avatar"), {}, format="multipart")
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data["code"], "avatar_missing")

    def test_upload_rejects_oversized_file(self):
        # Build a file whose declared size (via content) exceeds 5MB.
        big = io.BytesIO(b"0" * (5 * 1024 * 1024 + 1))
        big.name = "big.png"
        # Django's SimpleUploadedFile infers content_type from name/ext
        # when using multipart via the test client with a raw name, but
        # to keep the content_type check meaningful we set it explicitly.
        from django.core.files.uploadedfile import SimpleUploadedFile

        upload = SimpleUploadedFile("big.png", big.read(), content_type="image/png")
        response = self.client.post(reverse("profiles:me-avatar"), {"avatar": upload}, format="multipart")
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data["code"], "avatar_too_large")

    def test_upload_rejects_unsupported_type(self):
        from django.core.files.uploadedfile import SimpleUploadedFile

        upload = SimpleUploadedFile("doc.txt", b"not an image", content_type="text/plain")
        response = self.client.post(reverse("profiles:me-avatar"), {"avatar": upload}, format="multipart")
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data["code"], "avatar_invalid_type")

    def test_delete_avatar(self):
        image = _png_bytes()
        upload = io.BytesIO(image.read())
        upload.name = "avatar.png"
        self.client.post(reverse("profiles:me-avatar"), {"avatar": upload}, format="multipart")
        response = self.client.delete(reverse("profiles:me-avatar"))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIsNone(response.data["avatar_url"])


class PresenceTests(ProfileTestCase):
    def setUp(self):
        super().setUp()
        self.user = _make_user("+23276200040")
        self.client.force_authenticate(self.user)

    def test_heartbeat_marks_online(self):
        response = self.client.post(reverse("profiles:me-presence"))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertTrue(response.data["is_online"])
        self.user.profile.refresh_from_db()
        self.assertTrue(self.user.profile.is_online)

    def test_going_offline(self):
        self.client.post(reverse("profiles:me-presence"))
        response = self.client.delete(reverse("profiles:me-presence"))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertFalse(response.data["is_online"])


# ---------------------------------------------------------------------------
# Public profile viewing + privacy masking (US-3.2)
# ---------------------------------------------------------------------------
class PublicProfileVisibilityTests(ProfileTestCase):
    def setUp(self):
        super().setUp()
        self.owner = _make_user("+23276200050")
        self.viewer = _make_user("+23276200051")
        self.owner.profile.profile_visibility = PrivacyLevel.EVERYONE
        self.owner.profile.display_name = "Owner Name"
        self.owner.profile.bio = "Owner bio"
        self.owner.profile.location_text = "Freetown"
        self.owner.profile.save()
        self.client.force_authenticate(self.viewer)

    def _get(self):
        return self.client.get(reverse("profiles:by-id", args=[self.owner.id]))

    def test_everyone_visibility_shows_full_profile(self):
        response = self._get()
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["bio"], "Owner bio")
        self.assertEqual(response.data["location_text"], "Freetown")

    def test_contacts_only_hides_bio_and_location_for_non_contact(self):
        self.owner.profile.profile_visibility = PrivacyLevel.CONTACTS
        self.owner.profile.save()
        response = self._get()
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIsNone(response.data["bio"])
        self.assertIsNone(response.data["location_text"])
        # Minimal public identity still shown:
        self.assertEqual(response.data["username"], self.owner.profile.username)

    def test_contacts_only_shows_full_profile_when_viewer_is_a_contact(self):
        self.owner.profile.profile_visibility = PrivacyLevel.CONTACTS
        self.owner.profile.save()
        Contact.objects.create(owner=self.owner, contact_user=self.viewer)
        response = self._get()
        self.assertEqual(response.data["bio"], "Owner bio")

    def test_nobody_hides_from_everyone_except_owner(self):
        self.owner.profile.profile_visibility = PrivacyLevel.NOBODY
        self.owner.profile.save()
        response = self._get()
        self.assertIsNone(response.data["bio"])

        self.client.force_authenticate(self.owner)
        own_response = self.client.get(reverse("profiles:me"))
        self.assertEqual(own_response.data["bio"], "Owner bio")

    def test_status_visibility_independent_of_profile_visibility(self):
        self.owner.profile.is_online = True
        self.owner.profile.status_visibility = PrivacyLevel.NOBODY
        self.owner.profile.save()
        response = self._get()
        # Profile still fully visible (default EVERYONE)...
        self.assertEqual(response.data["bio"], "Owner bio")
        # ...but presence is hidden per the separate status control.
        self.assertFalse(response.data["is_online"])
        self.assertIsNone(response.data["last_seen_at"])

    def test_can_message_and_can_call_reflect_permission_fields(self):
        self.owner.profile.message_permission = PrivacyLevel.NOBODY
        self.owner.profile.call_permission = PrivacyLevel.EVERYONE
        self.owner.profile.save()
        response = self._get()
        self.assertFalse(response.data["can_message"])
        self.assertTrue(response.data["can_call"])

    def test_lookup_by_username(self):
        response = self.client.get(reverse("profiles:by-username", args=[self.owner.profile.username]))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["user_id"], str(self.owner.id))

    def test_lookup_by_username_case_insensitive(self):
        response = self.client.get(
            reverse("profiles:by-username", args=[self.owner.profile.username.upper()])
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)

    def test_unknown_user_id_returns_404(self):
        import uuid

        response = self.client.get(reverse("profiles:by-id", args=[uuid.uuid4()]))
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)


# ---------------------------------------------------------------------------
# Search
# ---------------------------------------------------------------------------
class SearchTests(ProfileTestCase):
    def setUp(self):
        super().setUp()
        self.searcher = _make_user("+23276200060")
        self.target = _make_user("+23276200061")
        self.target.profile.username = "amara_trades"
        self.target.profile.display_name = "Amara Trades Co"
        self.target.profile.save()
        self.blocked_target = _make_user("+23276200062")
        self.blocked_target.profile.username = "amara_blocked"
        self.blocked_target.profile.save()
        self.client.force_authenticate(self.searcher)

    def test_search_by_username_prefix(self):
        response = self.client.get(reverse("profiles:search"), {"q": "amara"})
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        usernames = {r["username"] for r in response.data["results"]}
        self.assertIn("amara_trades", usernames)
        self.assertIn("amara_blocked", usernames)

    def test_search_excludes_blocked_users(self):
        BlockedUser.objects.create(blocker=self.searcher, blocked=self.blocked_target)
        response = self.client.get(reverse("profiles:search"), {"q": "amara"})
        usernames = {r["username"] for r in response.data["results"]}
        self.assertNotIn("amara_blocked", usernames)
        self.assertIn("amara_trades", usernames)

    def test_search_excludes_self(self):
        self.searcher.profile.username = "amara_self"
        self.searcher.profile.save()
        response = self.client.get(reverse("profiles:search"), {"q": "amara"})
        usernames = {r["username"] for r in response.data["results"]}
        self.assertNotIn("amara_self", usernames)

    def test_search_by_display_name(self):
        response = self.client.get(reverse("profiles:search"), {"q": "Trades Co"})
        usernames = {r["username"] for r in response.data["results"]}
        self.assertIn("amara_trades", usernames)

    def test_search_rejects_short_query(self):
        response = self.client.get(reverse("profiles:search"), {"q": "a"})
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)


# ---------------------------------------------------------------------------
# Blocking (privacy: block overrides everything; removes contact)
# ---------------------------------------------------------------------------
class BlockingTests(ProfileTestCase):
    def setUp(self):
        super().setUp()
        self.user = _make_user("+23276200070")
        self.other = _make_user("+23276200071")
        self.client.force_authenticate(self.user)

    def test_block_user(self):
        response = self.client.post(reverse("profiles:block"), {"user_id": str(self.other.id)}, format="json")
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)
        self.assertTrue(BlockedUser.objects.filter(blocker=self.user, blocked=self.other).exists())

    def test_cannot_block_self(self):
        response = self.client.post(reverse("profiles:block"), {"user_id": str(self.user.id)}, format="json")
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_blocking_removes_existing_contact(self):
        Contact.objects.create(owner=self.user, contact_user=self.other)
        self.client.post(reverse("profiles:block"), {"user_id": str(self.other.id)}, format="json")
        self.assertFalse(Contact.objects.filter(owner=self.user, contact_user=self.other).exists())

    def test_unblock_user(self):
        BlockedUser.objects.create(blocker=self.user, blocked=self.other)
        response = self.client.delete(reverse("profiles:unblock", args=[self.other.id]))
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)
        self.assertFalse(BlockedUser.objects.filter(blocker=self.user, blocked=self.other).exists())

    def test_unblock_nonexistent_returns_404(self):
        response = self.client.delete(reverse("profiles:unblock", args=[self.other.id]))
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

    def test_blocked_list(self):
        BlockedUser.objects.create(blocker=self.user, blocked=self.other)
        response = self.client.get(reverse("profiles:blocked-list"))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(len(response.data), 1)
        self.assertEqual(response.data[0]["user_id"], str(self.other.id))

    def test_block_overrides_everyone_visibility(self):
        # Owner's profile is fully public (default EVERYONE), but once
        # blocked in either direction the viewer must not see private
        # fields - see PublicProfileSerializer.to_representation.
        self.other.profile.display_name = "Should Be Hidden"
        self.other.profile.bio = "Should be hidden"
        self.other.profile.save()
        BlockedUser.objects.create(blocker=self.user, blocked=self.other)

        response = self.client.get(reverse("profiles:by-id", args=[self.other.id]))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIsNone(response.data["display_name"])
        self.assertIsNone(response.data["bio"])
        self.assertFalse(response.data["can_message"])
        self.assertFalse(response.data["can_call"])

    def test_block_is_bidirectional_for_visibility(self):
        # `other` blocks `user` -> `user` viewing `other` should also be
        # restricted (is_blocked_either_direction).
        BlockedUser.objects.create(blocker=self.other, blocked=self.user)
        response = self.client.get(reverse("profiles:by-id", args=[self.other.id]))
        self.assertFalse(response.data["can_message"])


class PrivacySettingsEndpointTests(ProfileTestCase):
    def setUp(self):
        super().setUp()
        self.user = _make_user("+23276200080")
        self.client.force_authenticate(self.user)

    def test_get_privacy_settings(self):
        response = self.client.get(reverse("profiles:me-privacy"))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["profile_visibility"], PrivacyLevel.CONTACTS)

    def test_patch_privacy_settings(self):
        response = self.client.patch(
            reverse("profiles:me-privacy"),
            {"message_permission": "nobody", "call_permission": "contacts"},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["message_permission"], "nobody")
        self.assertEqual(response.data["call_permission"], "contacts")
        self.user.profile.refresh_from_db()
        self.assertEqual(self.user.profile.message_permission, "nobody")
