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
