import uuid

from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.core.files.uploadedfile import SimpleUploadedFile
from django.urls import reverse
from rest_framework.test import APITestCase

from apps.messaging.models import Attachment, Conversation, Message, MessageStatus
from apps.profiles.models import BlockedUser
from apps.social.models import Bookmark, Post


class EchoRedesignContracts(APITestCase):
    def setUp(self):
        cache.clear()
        user = get_user_model()
        self.creator = user.objects.create_user(phone_number="+23276000221", password="A-valid-password-4!")
        self.viewer = user.objects.create_user(phone_number="+23276000222", password="A-valid-password-4!")
        self.client.force_authenticate(self.viewer)

    def test_bookmark_is_idempotent_private_and_rechecks_the_echo_audience(self):
        echo = Post.objects.create(author=self.creator, body="Salone news", audience="public")
        path = f"/api/v1/social/posts/{echo.pk}/bookmark/"
        saved = "/api/v1/social/posts/?feed=saved"
        for _ in range(2):
            self.assertEqual(self.client.post(path, {}, format="json").data, {"saved_by_me": True})
        self.assertEqual(Bookmark.objects.count(), 1)
        self.assertEqual(self.client.get(saved).data["count"], 1)

        self.client.force_authenticate(self.creator)
        self.assertEqual(self.client.get(saved).data["count"], 0)

        self.client.force_authenticate(self.viewer)
        echo.audience = "private"
        echo.save(update_fields=["audience"])
        self.assertEqual(self.client.get(saved).data["count"], 0)
        self.assertEqual(self.client.post(path, {}, format="json").status_code, 404)

    def test_search_intersects_the_existing_visibility_rules(self):
        Post.objects.create(author=self.creator, body="#Salone public", audience="public")
        Post.objects.create(author=self.creator, body="#Salone private", audience="private")
        path = "/api/v1/social/posts/"
        result = self.client.get(path, {"q": "#Salone"})
        self.assertEqual([item["body"] for item in result.data["results"]], ["#Salone public"])
        self.assertEqual(self.client.get(path, {"q": "a" * 81}).status_code, 400)
        BlockedUser.objects.create(blocker=self.creator, blocked=self.viewer)
        self.assertEqual(self.client.get(path, {"q": "#Salone"}).data["count"], 0)

    def test_direct_retry_after_response_loss_creates_one_message_and_receipt(self):
        conversation = Conversation.get_or_create_direct(self.creator.pk, self.viewer.pk)
        path = f"/api/v1/messaging/conversations/{conversation.pk}/messages/"
        attempt = {"body": "Test message", "client_id": str(uuid.uuid4())}
        first = self.client.post(path, attempt, format="json")
        replay = self.client.post(path, attempt, format="json")
        self.assertEqual(first.status_code, 201)
        self.assertEqual(replay.status_code, 200)
        self.assertEqual(first.data["id"], replay.data["id"])
        self.assertEqual(Message.objects.filter(conversation=conversation).count(), 1)
        self.assertEqual(MessageStatus.objects.filter(message_id=first.data["id"]).count(), 1)

    def test_attachment_retry_preserves_caption_and_creates_one_file(self):
        conversation = Conversation.get_or_create_direct(self.creator.pk, self.viewer.pk)
        path = reverse("messaging:message-attachment-upload", args=[conversation.pk])
        client_id = str(uuid.uuid4())

        def upload():
            return self.client.post(
                path,
                {
                    "body": "These are the meeting notes.",
                    "client_id": client_id,
                    "message_type": "document",
                    "file": SimpleUploadedFile("notes.txt", b"Meeting notes", content_type="text/plain"),
                },
                format="multipart",
            )

        first, replay = upload(), upload()
        self.assertEqual(first.status_code, 201)
        self.assertEqual(replay.status_code, 200)
        self.assertEqual(replay.data["id"], first.data["id"])
        self.assertEqual(replay.data["body"], "These are the meeting notes.")
        self.assertEqual(Message.objects.filter(conversation=conversation).count(), 1)
        self.assertEqual(Attachment.objects.filter(message__conversation=conversation).count(), 1)
