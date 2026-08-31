"""Automated tests for apps.contacts (Sprint 3)."""

from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.urls import reverse
from rest_framework import status
from rest_framework.test import APITestCase

from apps.profiles.models import BlockedUser

from .models import Contact

User = get_user_model()


def _make_user(phone):
    return User.objects.create_user(phone_number=phone, password="Correct-Horse-42!")


class ContactsTestCase(APITestCase):
    def setUp(self):
        super().setUp()
        cache.clear()
        self.addCleanup(cache.clear)


class ContactListCreateTests(ContactsTestCase):
    def setUp(self):
        super().setUp()
        self.owner = _make_user("+23276300001")
        self.friend = _make_user("+23276300002")
        self.client.force_authenticate(self.owner)

    def test_list_empty_initially(self):
        response = self.client.get(reverse("contacts:list-create"))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data, [])

    def test_add_contact_by_user_id(self):
        response = self.client.post(
            reverse("contacts:list-create"),
            {"user_id": str(self.friend.id), "alias": "Best Friend"},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data["alias"], "Best Friend")
        self.assertEqual(response.data["username"], self.friend.profile.username)
        self.assertTrue(Contact.objects.filter(owner=self.owner, contact_user=self.friend).exists())

    def test_add_contact_by_username(self):
        response = self.client.post(
            reverse("contacts:list-create"),
            {"username": self.friend.profile.username},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)

    def test_add_contact_unknown_username(self):
        response = self.client.post(
            reverse("contacts:list-create"), {"username": "does_not_exist_xyz"}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_cannot_add_self(self):
        response = self.client.post(
            reverse("contacts:list-create"), {"user_id": str(self.owner.id)}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data["code"], "self_contact")

    def test_cannot_add_blocked_user(self):
        BlockedUser.objects.create(blocker=self.owner, blocked=self.friend)
        response = self.client.post(
            reverse("contacts:list-create"), {"user_id": str(self.friend.id)}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data["code"], "blocked")

    def test_adding_same_contact_twice_is_idempotent(self):
        self.client.post(reverse("contacts:list-create"), {"user_id": str(self.friend.id)}, format="json")
        response = self.client.post(
            reverse("contacts:list-create"),
            {"user_id": str(self.friend.id), "alias": "Updated Alias"},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(Contact.objects.filter(owner=self.owner).count(), 1)
        self.assertEqual(response.data["alias"], "Updated Alias")

    def test_list_after_adding(self):
        Contact.objects.create(owner=self.owner, contact_user=self.friend, alias="Friend")
        response = self.client.get(reverse("contacts:list-create"))
        self.assertEqual(len(response.data), 1)
        self.assertEqual(response.data[0]["alias"], "Friend")

    def test_requires_authentication(self):
        self.client.force_authenticate(None)
        response = self.client.get(reverse("contacts:list-create"))
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)


class ContactDetailTests(ContactsTestCase):
    def setUp(self):
        super().setUp()
        self.owner = _make_user("+23276300010")
        self.friend = _make_user("+23276300011")
        self.contact = Contact.objects.create(owner=self.owner, contact_user=self.friend)
        self.client.force_authenticate(self.owner)

    def test_rename_contact(self):
        response = self.client.patch(
            reverse("contacts:detail", args=[self.contact.id]),
            {"alias": "New Alias"},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["alias"], "New Alias")

    def test_delete_contact(self):
        response = self.client.delete(reverse("contacts:detail", args=[self.contact.id]))
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)
        self.assertFalse(Contact.objects.filter(id=self.contact.id).exists())

    def test_cannot_access_other_users_contact(self):
        stranger = _make_user("+23276300012")
        self.client.force_authenticate(stranger)
        response = self.client.delete(reverse("contacts:detail", args=[self.contact.id]))
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

    def test_patch_unknown_contact_returns_404(self):
        import uuid

        response = self.client.patch(
            reverse("contacts:detail", args=[uuid.uuid4()]), {"alias": "x"}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)
