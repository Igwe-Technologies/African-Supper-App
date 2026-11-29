import io
import tempfile
import wave
from datetime import timedelta
from uuid import uuid4

from asgiref.sync import async_to_sync
from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import override_settings
from django.utils import timezone
from PIL import Image
from rest_framework.test import APITestCase

from apps.groups.models import GroupMessage
from apps.profiles.models import BlockedUser, FamilyLink

User = get_user_model()


class GroupUpgradesTests(APITestCase):
    @classmethod
    def setUpTestData(cls):
        cls.owner, cls.member, cls.other = [
            User.objects.create_user(email=f"group-upgrade{n}@example.test") for n in range(3)
        ]

    def setUp(self):
        cache.clear()
        self.client.force_authenticate(self.owner)
        response = self.client.post("/api/v1/groups/", {"name": "Test group"})
        self.assertEqual(response.status_code, 201)
        self.group = "/api/v1/groups/" + response.data["id"] + "/"
        self.client.post(self.group + "invite/", {"user_id": self.member.id})
        self.client.force_authenticate(self.member)
        self.assertEqual(self.client.post(self.group + "accept/").status_code, 200)

    def test_private_voice_upload_and_safe_retry(self):
        def recording():
            buffer = io.BytesIO()
            with wave.open(buffer, "wb") as audio:
                audio.setparams((1, 2, 8000, 0, "NONE", "not compressed"))
                audio.writeframes(bytes(16000))
            return SimpleUploadedFile("sample.wav", buffer.getvalue(), content_type="audio/wav")

        with tempfile.TemporaryDirectory() as directory, override_settings(MEDIA_ROOT=directory):
            endpoint = self.group + "messages/attachment/"
            key = str(uuid4())
            first = self.client.post(endpoint, {"file": recording(), "client_id": key}, format="multipart")
            self.assertEqual(first.status_code, 201, first.data)
            again = self.client.post(endpoint, {"file": recording(), "client_id": key}, format="multipart")
            self.assertEqual(again.status_code, 200, again.data)
            self.assertEqual(first.data["id"], again.data["id"])
            self.assertEqual(GroupMessage.objects.count(), 1)
            detail = first.data["attachment"]
            self.assertEqual(detail["duration_seconds"], 1)
            url = detail["file_url"]
            receiver = self.client
            receiver.force_authenticate(self.owner)
            audio = receiver.get(url)
            self.assertEqual(audio["Cache-Control"], "private, no-store")
            self.assertTrue(b"".join(audio.streaming_content).startswith(b"RIFF"))
            info = receiver.head(url)
            self.assertEqual(info.status_code, 200)
            self.assertEqual(info["Accept-Ranges"], "bytes")
            partial = receiver.get(url, headers={"Range": "bytes=0-3", "If-Range": info["ETag"]})
            self.assertEqual(partial.status_code, 206)

            async def downloaded_part():
                return b"".join([chunk async for chunk in partial.streaming_content])

            self.assertEqual(async_to_sync(downloaded_part)(), b"RIFF")
            receiver.force_authenticate(self.other)
            self.assertEqual(receiver.get(url).status_code, 404)
            self.assertEqual(receiver.head(url).status_code, 404)
            receiver.force_authenticate(self.owner)
            self.assertEqual(receiver.delete(self.group + f"members/{self.member.id}/").status_code, 204)
            receiver.force_authenticate(self.member)
            self.assertEqual(receiver.get(url).status_code, 404)

    def test_group_owner_can_delegate_photo_and_link_management(self):
        avatar = self.group + "avatar/"
        link = self.group + "invite-link/"
        join = "/api/v1/groups/join-link/"
        self.assertEqual(self.client.post(link).status_code, 403)
        self.client.force_authenticate(self.owner)
        role = self.client.patch(self.group + f"members/{self.member.id}/", {"is_admin": True})
        self.assertEqual(role.data, {"role": "admin"})

        with tempfile.TemporaryDirectory() as directory, override_settings(MEDIA_ROOT=directory):
            self.client.force_authenticate(self.member)
            self.assertEqual(self.client.get(self.group).data["role"], "admin")
            img = io.BytesIO()
            Image.new("RGB", (24, 24)).save(img, "PNG")
            uploaded = self.client.post(
                avatar, {"avatar": SimpleUploadedFile("picture.png", img.getvalue())}, format="multipart"
            )
            self.assertEqual(uploaded.status_code, 200, uploaded.data)
            self.assertTrue(uploaded.data["avatar_url"])
            invite = self.client.post(link)
            self.assertEqual(invite.status_code, 200, invite.data)
            token = invite.data["token"]
            self.client.force_authenticate(self.other)
            self.assertEqual(self.client.get(avatar).status_code, 404)
            BlockedUser.objects.create(blocker=self.owner, blocked=self.other)
            self.assertEqual(self.client.post(join, {"token": token}).status_code, 404)
            BlockedUser.objects.filter(blocker=self.owner, blocked=self.other).delete()
            family = FamilyLink.objects.create(
                guardian=self.owner,
                child=self.other,
                accepted=True,
                contacts_only=False,
                groups_allowed=False,
            )
            self.assertEqual(self.client.post(join, {"token": token}).status_code, 403)
            family.delete()
            self.assertEqual(self.client.post(join, {"token": token}).status_code, 200)
            photo = self.client.get(avatar)
            self.assertEqual(photo.status_code, 200)
            self.assertTrue(photo["Cache-Control"].startswith("private"))
            self.assertTrue(b"".join(photo.streaming_content).startswith(b"\xff\xd8"))
            self.assertEqual(
                self.client.patch(self.group + f"members/{self.other.id}/", {"is_admin": True}).status_code,
                403,
            )
            self.client.force_authenticate(self.member)
            promote = self.group + f"members/{self.other.id}/"
            self.assertEqual(self.client.patch(promote, {"is_admin": True}).data, {"role": "admin"})
            self.assertEqual(self.client.patch(promote, {"is_admin": False}).status_code, 403)
            self.assertEqual(self.client.delete(link).status_code, 200)
            second = self.client.post(link).data["token"]
            self.assertNotEqual(token, second)
            self.client.force_authenticate(self.other)
            self.assertEqual(self.client.post(join, {"token": token}).status_code, 404)
            self.assertEqual(self.client.get(self.group).status_code, 200)
            self.assertEqual(self.client.get("/groups/join/").status_code, 200)

    def test_group_text_retries_are_deduplicated(self):
        key = str(uuid4())
        data = {"client_id": key, "body": "Sent over a weak connection"}
        endpoint = self.group + "messages/"
        self.assertEqual(self.client.post(endpoint, data).status_code, 201)
        self.assertEqual(self.client.post(endpoint, data).status_code, 200)
        self.assertEqual(self.client.post(endpoint, {**data, "body": "Changed"}).status_code, 400)
        self.assertEqual(GroupMessage.objects.count(), 1)

    def test_expired_link_cannot_be_used(self):
        self.client.force_authenticate(self.owner)
        token = self.client.post(self.group + "invite-link/").data["token"]
        from apps.groups.models import Group

        Group.objects.filter(invite_token=token).update(
            invite_expires_at=timezone.now() - timedelta(seconds=1)
        )
        self.client.force_authenticate(self.other)
        self.assertEqual(self.client.post("/api/v1/groups/join-link/", {"token": token}).status_code, 404)
