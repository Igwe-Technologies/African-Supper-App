"""Self-contained test settings; CI overrides DATABASE_URL for PostgreSQL."""

from .base import *  # noqa: F403,F401

DEBUG = True
SECRET_KEY = "test-only-key-not-for-production-1234567890"
DATABASES = {"default": env.db("DATABASE_URL", default="sqlite://:memory:")}  # noqa: F405
CACHES = {"default": {"BACKEND": "django.core.cache.backends.locmem.LocMemCache"}}
CHANNEL_LAYERS = {"default": {"BACKEND": "channels.layers.InMemoryChannelLayer"}}
MEDIA_ROOT = "/tmp/sankofa-test-media"
ALLOWED_HOSTS = ["testserver", "localhost"]
LOGGING = {"version": 1, "disable_existing_loggers": True}

PHONE_OTP_ENABLED = True
EMAIL_OTP_ENABLED = True
