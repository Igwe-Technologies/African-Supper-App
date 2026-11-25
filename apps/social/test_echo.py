import io
import subprocess
import tempfile
from pathlib import Path
from unittest.mock import patch

from asgiref.sync import async_to_sync
from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import override_settings
from imageio_ffmpeg import get_ffmpeg_exe
from PIL import Image
from rest_framework.test import APITestCase

from apps.notifications.models import Notification
from apps.profiles.models import BlockedUser, PrivacyLevel
from apps.social.exports import video_export, watermark
from apps.social.models import ContentMedia, Post, Repost

API = "/api/v1/"


def photo():
    raw = io.BytesIO()
    Image.new("RGB", (400, 300), (40, 140, 230)).save(raw, "PNG")
    return SimpleUploadedFile("original.png", raw.getvalue(), "image/png")


class EchoUpgradeTests(APITestCase):
    @classmethod
    def setUpTestData(cls):
        user = get_user_model()
        cls.author = user.objects.create_user(email="echo-author@example.test")
        cls.reposter = user.objects.create_user(email="reecho-person@example.test")
        cls.visitor = user.objects.create_user(email="echo-viewer@example.test")
        for account, name in [(cls.author, "Original Author"), (cls.reposter, "Michael")]:
            account.profile.display_name = name
            account.profile.profile_visibility = PrivacyLevel.EVERYONE
            account.profile.save(update_fields=["display_name", "profile_visibility"])

    def setUp(self):
        cache.clear()
        self.client.force_authenticate(self.author)

    def create(self, **fields):
        return self.client.post(API + "social/posts/", fields, format="json")

    def test_reecho_idempotency_inbox_destination_and_current_visibility(self):
        self.client.force_authenticate(self.reposter)
        original = Post.objects.create(author=self.author, body="Original words", audience="public")
        route = f"{API}social/posts/{original.pk}/repost/"
        with patch("apps.core.features.publish_repost_change") as signal:
            self.assertEqual(self.client.post(route).data["count"], 1)
            self.assertEqual(self.client.post(route).data["count"], 1)
            signal.assert_called_once_with(original.pk)
        self.assertEqual(Repost.objects.get().post_id, original.pk)
        self.assertEqual(Notification.objects.count(), 1)
        feed = self.client.get(f"{API}social/posts/?profile={self.reposter.pk}").data["results"][0]
        self.assertEqual(feed["body"], original.body)
        self.assertEqual(feed["author"], self.author.pk)
        self.assertEqual(feed["reposted_by"]["user_id"], str(self.reposter.pk))

        self.client.force_authenticate(self.author)
        inbox = self.client.get(API + "notifications/").data["results"][0]
        self.assertEqual(inbox["text"], "Michael ReEchoed your Echo.")
        outcome = self.client.get(f"{API}notifications/{inbox['id']}/destination/")
        self.assertEqual(outcome.data["target"], {"id": str(original.pk), "type": "post"})
        self.client.post(f"{API}notifications/{inbox['id']}/read/")
        self.client.force_authenticate(self.reposter)
        self.assertEqual(self.client.delete(route).data["count"], 0)
        self.client.post(route)
        self.assertEqual(Notification.objects.count(), 1)
        self.assertIsNotNone(Notification.objects.get().read_at)

        self.reposter.profile.profile_visibility = PrivacyLevel.NOBODY
        self.reposter.profile.save(update_fields=["profile_visibility"])
        self.client.force_authenticate(self.author)
        self.assertEqual(
            self.client.get(API + "notifications/").data["results"][0]["text"], "Someone ReEchoed your Echo."
        )
        self.reposter.profile.profile_visibility = PrivacyLevel.EVERYONE
        self.reposter.profile.save(update_fields=["profile_visibility"])
        BlockedUser.objects.create(blocker=self.author, blocked=self.reposter)
        self.client.force_authenticate(self.reposter)
        self.assertEqual(self.client.get(f"{API}social/posts/{original.pk}/").status_code, 404)
        self.assertEqual(self.client.post(route).status_code, 404)
        self.client.force_authenticate(self.author)
        self.assertEqual(
            self.client.get(API + "notifications/").data["results"][0]["text"], "Someone ReEchoed your Echo."
        )

    def test_mixed_echo_original_attribution_and_download_revocation(self):
        with tempfile.TemporaryDirectory() as directory, override_settings(MEDIA_ROOT=directory):
            picture = self.client.post(API + "social/media/", {"file": photo(), "kind": "photo"})
            self.assertEqual(picture.status_code, 201, picture.data)
            self.assertIsNotNone(picture.data["cover_path"])
            # A stored video ref can be attached next to the photo without duplication.
            video = ContentMedia.objects.create(owner=self.author, kind="video")
            response = self.create(
                body="Original text\nsecond line",
                audience="public",
                media_ids=[picture.data["id"], str(video.pk)],
                allow_photo_downloads=True,
                allow_card_exports=True,
            )
            self.assertEqual(response.status_code, 201, response.data)
            payload = response.data
            self.assertEqual([m["kind"] for m in payload["media"]], ["photo", "video"])
            self.assertEqual(ContentMedia.objects.filter(post_id=payload["id"]).count(), 2)
            self.client.force_authenticate(self.reposter)
            root = f"{API}social/posts/{payload['id']}/"
            self.client.post(root + "repost/")
            card = self.client.get(root + "card/")
            self.assertEqual(card.data["creator"]["username"], self.author.profile.username)
            self.assertEqual(card.data["body"], "Original text\nsecond line")
            url = API + payload["media"][0]["download_path"]
            with patch("apps.social.exports.watermark", wraps=watermark) as stamp:
                download = self.client.get(url)
                stamp.assert_called_once_with(self.author.profile.username)
            self.assertEqual(download.status_code, 200)
            self.assertEqual(download["Cache-Control"], "private, no-store")
            with Image.open(io.BytesIO(b"".join(download.streaming_content))) as result:
                self.assertEqual(result.format, "JPEG")
                self.assertNotEqual(result.getpixel((364, 269)), (40, 140, 230))
            self.client.force_authenticate(self.author)
            self.client.patch(
                root, {"allow_photo_downloads": False, "allow_card_exports": False}, format="json"
            )
            self.client.force_authenticate(self.reposter)
            self.assertEqual(self.client.get(root + "card/").status_code, 403)
            self.assertEqual(self.client.get(url).status_code, 404)
            Post.objects.filter(pk=payload["id"]).update(audience="private")
            self.assertEqual(self.client.get(root).status_code, 404)
            self.assertEqual(self.client.get(root + "card/").status_code, 404)

    def test_video_export_burns_moving_watermark_into_file(self):
        ffmpeg = get_ffmpeg_exe()
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            raw = root / "original.mp4"
            subprocess.run(
                [
                    ffmpeg,
                    "-loglevel",
                    "error",
                    "-y",
                    "-f",
                    "lavfi",
                    "-i",
                    "color=blue:s=240x320:d=6:r=5",
                    "-pix_fmt",
                    "yuv420p",
                    str(raw),
                ],
                check=True,
            )
            rendered = root / "out.mp4"
            with raw.open("rb") as source, video_export(source, watermark("creator")) as output:
                rendered.write_bytes(output.read())
            frames = []
            for seconds in ("1", "5"):
                frame = root / f"{seconds}.png"
                subprocess.run(
                    [
                        ffmpeg,
                        "-loglevel",
                        "error",
                        "-ss",
                        seconds,
                        "-i",
                        str(rendered),
                        "-frames:v",
                        "1",
                        str(frame),
                    ],
                    check=True,
                )
                with Image.open(frame) as image:
                    frames.append(image.convert("RGB"))
            # The top-left and bottom-right corners take turns showing the overlay.
            self.assertGreater(sum(frames[0].getpixel((210, 300))[:2]), 20)
            self.assertLess(sum(frames[1].getpixel((210, 300))[:2]), 20)
            self.assertLess(sum(frames[0].getpixel((30, 23))[:2]), 20)
            self.assertGreater(sum(frames[1].getpixel((30, 23))[:2]), 20)

    def test_public_policy_branding_and_legacy_links(self):
        response = self.client.get("/privacy/")
        self.assertContains(response, "Connecting Beyond Our Imaginary Boundaries.")
        self.assertContains(self.client.get("/terms/"), "Your Echoes and ReEchoes")
        original = Post.objects.create(author=self.author, body="Still here", audience="public")
        for section in ("posts", "echoes"):
            self.assertContains(self.client.get(f"/community/{section}/{original.pk}/"), "Open Echo in Echo")

    def test_video_seek_uses_authorized_byte_ranges(self):
        with tempfile.TemporaryDirectory() as directory, override_settings(MEDIA_ROOT=directory):
            post = Post.objects.create(author=self.author, audience="private", body="Private video")
            media = ContentMedia.objects.create(
                owner=self.author,
                post=post,
                kind="video",
                file=SimpleUploadedFile("encoded.mp4", b"0123456789"),
            )
            url = f"{API}social/media/{media.pk}/"
            result = self.client.get(url, headers={"Range": "bytes=3-6"})
            self.assertEqual(result.status_code, 206)
            self.assertEqual(result["Content-Range"], "bytes 3-6/10")

            async def contents():
                return b"".join([chunk async for chunk in result.streaming_content])

            self.assertEqual(async_to_sync(contents)(), b"3456")
            result.close()
            invalid = self.client.get(url, headers={"Range": "bytes=20-"})
            self.assertEqual(invalid.status_code, 416)
            self.assertEqual(invalid["Content-Range"], "bytes */10")
            self.client.force_authenticate(self.reposter)
            self.assertEqual(self.client.get(url, headers={"Range": "bytes=0-1"}).status_code, 404)
