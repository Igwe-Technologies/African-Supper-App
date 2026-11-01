"""Render startup must retain production protections without SMS credentials."""

import os
import subprocess
import sys

from django.test import SimpleTestCase


class RenderSettingsTests(SimpleTestCase):
    def test_render_bootstrap(self):
        environment = {
            **os.environ,
            "DJANGO_SETTINGS_MODULE": "config.settings.render",
            "SANKOFA_SECRET_SEED": "test-only-generated-seed-never-use-in-production-1234",
            "RENDER_EXTERNAL_HOSTNAME": "sankofa-test.onrender.com",
            "PHONE_OTP_ENABLED": "False",
            "EMAIL_OTP_ENABLED": "False",
        }
        subprocess.run(
            [
                sys.executable,
                "-c",
                "from django.conf import settings as s; "
                "assert not s.DEBUG; "
                "assert s.SECURE_SSL_REDIRECT; "
                "assert len(s.SECRET_KEY) == 128; "
                "assert 'sankofa-test.onrender.com' in s.ALLOWED_HOSTS; "
                "assert '*' not in s.ALLOWED_HOSTS; "
                "assert s.MEDIA_ROOT == '/var/data/media'; "
                "assert not s.PHONE_OTP_ENABLED; "
                "assert not s.EMAIL_OTP_ENABLED; "
                "assert s.STORAGES['default']['BACKEND'] == 'django.core.files.storage.FileSystemStorage'",
            ],
            env=environment,
            check=True,
            timeout=30,
            capture_output=True,
        )

    def test_missing_seed_fails_closed(self):
        environment = {**os.environ, "DJANGO_SETTINGS_MODULE": "config.settings.render"}
        environment.pop("SANKOFA_SECRET_SEED", None)
        result = subprocess.run(
            [sys.executable, "-c", "from django.conf import settings; print(settings.DEBUG)"],
            env=environment,
            timeout=30,
            capture_output=True,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"Configure the Render-generated SANKOFA_SECRET_SEED", result.stderr)


class FreeHostingTests(SimpleTestCase):
    def test_upload_rejected_before_reading_body(self):
        from django.test import RequestFactory

        from apps.core.free_hosting import UploadGuardMiddleware

        middleware = UploadGuardMiddleware(lambda request: self.fail("Upload reached application"))
        response = middleware(
            RequestFactory().post(
                "/api/v1/upload/", data=b"test", content_type="multipart/form-data; boundary=test"
            )
        )
        self.assertEqual(response.status_code, 503)
        self.assertIn(b"storage_unavailable", response.content)

    def test_json_messages_still_work(self):
        from django.http import HttpResponse
        from django.test import RequestFactory

        from apps.core.free_hosting import UploadGuardMiddleware

        middleware = UploadGuardMiddleware(lambda request: HttpResponse(status=201))
        self.assertEqual(
            middleware(
                RequestFactory().post("/api/v1/messages/", data="{}", content_type="application/json")
            ).status_code,
            201,
        )

    def test_storage_rejects_non_http_writes(self):
        from django.core.exceptions import PermissionDenied
        from django.core.files.base import ContentFile

        from apps.core.free_hosting import DisabledUploadStorage

        with self.assertRaises(PermissionDenied):
            DisabledUploadStorage(location="/tmp/sankofa-free-test").save("test.txt", ContentFile(b"private"))
