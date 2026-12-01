"""Render deployment settings; secrets are generated and retained by Render."""

import hashlib
import os

from django.core.exceptions import ImproperlyConfigured

# Render generates 32 random bytes encoded as base64 (44 characters).
# Derive a stable, domain-separated Django key without reducing that entropy.
seed = os.environ.get("SANKOFA_SECRET_SEED", "")
if len(seed) < 43:
    raise ImproperlyConfigured("Configure the Render-generated SANKOFA_SECRET_SEED.")
os.environ["DJANGO_SECRET_KEY"] = hashlib.sha512(("sankofa-django-v1:" + seed).encode()).hexdigest()

from .prod import *  # noqa: E402,F401,F403

hostname = os.environ.get("RENDER_EXTERNAL_HOSTNAME", "")
if hostname:
    ALLOWED_HOSTS = [*ALLOWED_HOSTS, hostname]  # noqa: F405
    CSRF_TRUSTED_ORIGINS = ["https://" + hostname]
MEDIA_ROOT = os.environ.get("SANKOFA_MEDIA_ROOT", "/var/data/media")
MIDDLEWARE = [*MIDDLEWARE]  # noqa: F405
MIDDLEWARE.insert(1, "whitenoise.middleware.WhiteNoiseMiddleware")
STORAGES = {
    "default": {"BACKEND": "django.core.files.storage.FileSystemStorage"},
    "staticfiles": {"BACKEND": "whitenoise.storage.CompressedManifestStaticFilesStorage"},
}

# Only the published Echo website belongs here. Account media stays behind Django.
WHITENOISE_ROOT = BASE_DIR / "web" / "public"  # noqa: F405
WHITENOISE_INDEX_FILE = True
WHITENOISE_MIMETYPES = {".mjs": "text/javascript"}
