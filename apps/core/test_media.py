import io
import wave
from unittest.mock import Mock

from botocore.exceptions import ClientError
from django.core.files.base import ContentFile
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import SimpleTestCase, override_settings
from PIL import Image

from apps.core.media_storage import MediaStorageUnavailable, PrivateMediaStorage
from apps.core.media_validation import clean_photo, validate_recorded_wave


def wave_bytes(seconds=1):
    output = io.BytesIO()
    with wave.open(output, "wb") as audio:
        audio.setnchannels(1)
        audio.setsampwidth(2)
        audio.setframerate(16000)
        audio.writeframes(b"\0\0" * 16000 * seconds)
    return output.getvalue()


class MediaValidationTests(SimpleTestCase):
    def test_photo_resized_and_metadata_removed(self):
        raw = io.BytesIO()
        image = Image.new("RGB", (2400, 1200), "blue")
        exif = Image.Exif()
        exif[270] = "private description"
        image.save(raw, format="JPEG", exif=exif)
        cleaned = clean_photo(SimpleUploadedFile("private-location.jpg", raw.getvalue()))
        self.assertEqual(cleaned.name, "photo.jpg")
        self.assertEqual(cleaned.content_type, "image/jpeg")
        with Image.open(cleaned) as result:
            self.assertEqual(result.size, (1600, 800))
            self.assertFalse(result.getexif())

    def test_fake_photo_rejected(self):
        with self.assertRaises(Exception):
            clean_photo(SimpleUploadedFile("photo.jpg", b"not an image"))

    def test_wave_duration_computed_from_data(self):
        self.assertEqual(validate_recorded_wave(io.BytesIO(wave_bytes(2))), 2)

    def test_wave_too_long_rejected(self):
        with self.assertRaises(ValueError):
            validate_recorded_wave(io.BytesIO(wave_bytes(61)))

    def test_truncated_wave_rejected(self):
        with self.assertRaises(ValueError):
            validate_recorded_wave(io.BytesIO(wave_bytes()[:-10]))

    def test_fake_wave_rejected(self):
        with self.assertRaises(ValueError):
            validate_recorded_wave(io.BytesIO(b"not audio"))


@override_settings(MEDIA_S3_BUCKET="private-test")
class PrivateStorageTests(SimpleTestCase):
    def setUp(self):
        self.storage = PrivateMediaStorage()
        self.storage.client = Mock()

    def test_upload_uses_private_cache_and_random_key(self):
        name = self.storage.save("messages/personal-name.wav", ContentFile(b"voice"))
        self.assertNotIn("personal-name", name)
        call = self.storage.client.put_object.call_args.kwargs
        self.assertEqual(call["Bucket"], "private-test")
        self.assertEqual(call["CacheControl"], "private, no-store")
        self.assertNotIn("ACL", call)
        self.assertEqual(call["Body"].read(), b"voice")

    def test_public_url_unavailable(self):
        with self.assertRaises(NotImplementedError):
            self.storage.url("private.jpg")

    def test_read_stream_and_delete(self):
        self.storage.client.get_object.return_value = {"Body": io.BytesIO(b"private")}
        with self.storage.open("photo.jpg") as photo:
            self.assertEqual(photo.read(), b"private")
        self.storage.delete("photo.jpg")
        self.storage.client.delete_object.assert_called_once_with(Bucket="private-test", Key="photo.jpg")

    def test_missing_object(self):
        self.storage.client.head_object.side_effect = ClientError({"Error": {"Code": "404"}}, "HeadObject")
        self.assertFalse(self.storage.exists("missing"))

    def test_provider_errors_do_not_expose_details(self):
        self.storage.client.put_object.side_effect = ClientError(
            {"Error": {"Code": "AccessDenied", "Message": "sensitive provider detail"}}, "PutObject"
        )
        with self.assertRaises(MediaStorageUnavailable) as raised:
            self.storage.save("photo.jpg", ContentFile(b"photo"))
        self.assertNotIn("sensitive", str(raised.exception))
