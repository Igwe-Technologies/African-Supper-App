"""Production settings - hardened defaults.

All values MUST be supplied via environment variables / secret manager.
This module intentionally fails loud (via base.py env() calls without
insecure defaults) if critical secrets are missing in a real deployment.
"""

from django.core.exceptions import ImproperlyConfigured

from .base import *  # noqa: F401,F403

DEBUG = False

SECURE_SSL_REDIRECT = env.bool("DJANGO_SECURE_SSL_REDIRECT", default=True)  # noqa: F405
# Readiness exposes no user data and must also work for container-local HTTP probes.
SECURE_REDIRECT_EXEMPT = [r"^api/v1/health/$"]
SESSION_COOKIE_SECURE = True
CSRF_COOKIE_SECURE = True
SECURE_HSTS_SECONDS = 31536000
SECURE_HSTS_INCLUDE_SUBDOMAINS = True
SECURE_HSTS_PRELOAD = True
SECURE_CONTENT_TYPE_NOSNIFF = True
X_FRAME_OPTIONS = "DENY"

# The official Flutter web client uses the same bearer-token API as Android.
CORS_ALLOWED_ORIGINS = list(
    dict.fromkeys(
        [
            *CORS_ALLOWED_ORIGINS,  # noqa: F405
            "https://echo-app-guide.lunarguide1.chatgpt.site",
        ]
    )
)
CORS_ALLOW_ALL_ORIGINS = False


if SECRET_KEY == "unsafe-dev-only-change-me" or len(SECRET_KEY) < 50:  # noqa: F405
    raise ImproperlyConfigured("Set a unique DJANGO_SECRET_KEY of at least 50 characters.")
if (PHONE_OTP_ENABLED or EMAIL_OTP_ENABLED) and OTP_PROVIDER != "production":  # noqa: F405
    raise ImproperlyConfigured("Production requires OTP_PROVIDER=production.")
if PHONE_OTP_ENABLED and not all([TWILIO_ACCOUNT_SID, TWILIO_AUTH_TOKEN, TWILIO_FROM_NUMBER]):  # noqa: F405
    raise ImproperlyConfigured("Configure SMS delivery before starting production.")
if EMAIL_OTP_ENABLED and (  # noqa: F405
    EMAIL_BACKEND != "django.core.mail.backends.smtp.EmailBackend" or not EMAIL_HOST  # noqa: F405
):  # noqa: F405
    raise ImproperlyConfigured("Configure a real SMTP email backend and EMAIL_HOST.")
# Only enable this behind a trusted reverse proxy which strips incoming forwarded headers.
if env.bool("TRUST_PROXY_SSL_HEADER", default=False):  # noqa: F405
    SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")
