from types import SimpleNamespace

from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import override_settings
from rest_framework.test import APITestCase

from apps.authentication.providers import OTPDeliveryError, get_otp_provider
from apps.authentication.services import issue_tokens_for_device
from apps.messaging.models import Attachment, Conversation, Message
from apps.messaging.serializers import MessageSerializer

User = get_user_model()


class PrivacyRegressionTests(APITestCase):
    def setUp(self):
        cache.clear()
        self.a = User.objects.create_user(
            phone_number="+23276000701", password="Correct-Horse-42!", phone_verified=True
        )
        self.b = User.objects.create_user(
            phone_number="+23276000702", password="Correct-Horse-42!", phone_verified=True
        )
        self.c = User.objects.create_user(
            phone_number="+23276000703", password="Correct-Horse-42!", phone_verified=True
        )
        self.conv = Conversation.get_or_create_direct(self.a.id, self.b.id)

    def session(self):
        return issue_tokens_for_device(user=self.a, device_id="same", platform="android")

    def test_relogin_revokes_old_access_and_refresh(self):
        access, refresh, _ = self.session()
        self.session()
        r = self.client.get("/api/v1/auth/me/", HTTP_AUTHORIZATION="Bearer " + access)
        self.assertEqual(r.status_code, 401)
        self.assertEqual(
            self.client.post("/api/v1/auth/token/refresh/", {"refresh": refresh}).status_code, 401
        )

    def test_revoked_session_rejects_access_and_refresh(self):
        access, refresh, device = self.session()
        device.revoke()
        self.assertEqual(
            self.client.get("/api/v1/auth/me/", HTTP_AUTHORIZATION="Bearer " + access).status_code, 401
        )
        self.assertEqual(
            self.client.post("/api/v1/auth/token/refresh/", {"refresh": refresh}).status_code, 401
        )

    def test_inactive_user_cannot_refresh(self):
        _, refresh, _ = self.session()
        self.a.is_active = False
        self.a.save()
        self.assertEqual(
            self.client.post("/api/v1/auth/token/refresh/", {"refresh": refresh}).status_code, 401
        )

    def test_private_status_hidden_in_chat(self):
        p = self.b.profile
        p.is_online = True
        p.save()
        self.client.force_authenticate(self.a)
        self.assertFalse(
            self.client.get("/api/v1/messaging/conversations/").data[0]["other_participant"]["is_online"]
        )

    def attachment(self):
        m = Message.objects.create(conversation=self.conv, sender=self.a, message_type="document")
        f = Attachment.objects.create(
            message=m,
            file=SimpleUploadedFile("private.txt", b"private"),
            file_name="private.txt",
            file_size=7,
            content_type="text/plain",
        )
        return m, f

    def test_private_attachment_requires_membership(self):
        _, f = self.attachment()
        url = f"/api/v1/messaging/attachments/{f.id}/"
        self.assertEqual(self.client.get(url).status_code, 401)
        self.client.force_authenticate(self.c)
        self.assertEqual(self.client.get(url).status_code, 403)
        self.client.force_authenticate(self.b)
        r = self.client.get(url)
        self.assertEqual(r.status_code, 200)
        # Consume through the test client's wrapper so response cleanup preserves
        # the surrounding test transaction, including on PostgreSQL.
        self.assertEqual(b"".join(r.streaming_content), b"private")

    def test_deleted_attachment_not_serialized_or_downloadable(self):
        m, f = self.attachment()
        ident = f.id
        m.soft_delete()
        m.refresh_from_db()
        self.assertIsNone(MessageSerializer(m, context={"request": None}).data["attachment"])
        self.client.force_authenticate(self.b)
        self.assertEqual(self.client.get(f"/api/v1/messaging/attachments/{ident}/").status_code, 404)

    def test_bad_uuid_is_validation_error(self):
        self.client.force_authenticate(self.a)
        self.assertEqual(
            self.client.post("/api/v1/messaging/conversations/", {"user_id": "bad"}).status_code, 400
        )

    def test_other_users_refresh_cannot_be_logged_out(self):
        _, refresh, _ = self.session()
        self.client.force_authenticate(self.b)
        self.assertEqual(self.client.post("/api/v1/auth/logout/", {"refresh": refresh}).status_code, 403)

    @override_settings(DEBUG=False, OTP_PROVIDER="console")
    def test_console_provider_forbidden_outside_debug(self):
        with self.assertRaises(OTPDeliveryError):
            get_otp_provider()

    def test_private_api_not_cacheable(self):
        self.client.force_authenticate(self.a)
        self.assertEqual(self.client.get("/api/v1/auth/me/")["Cache-Control"], "private, no-store")

    def test_recipient_serialization_does_not_mark_message_mine(self):
        m = Message.objects.create(conversation=self.conv, sender=self.a, message_type="text", body="hi")
        request = SimpleNamespace(user=self.b, build_absolute_uri=lambda u: u)
        self.assertFalse(MessageSerializer(m, context={"request": request}).data["is_mine"])

    def test_invalid_avatar_bytes_rejected(self):
        self.client.force_authenticate(self.a)
        r = self.client.post(
            "/api/v1/profiles/me/avatar/",
            {"avatar": SimpleUploadedFile("x.png", b"not an image", content_type="image/png")},
            format="multipart",
        )
        self.assertEqual(r.status_code, 400)
