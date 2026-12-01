"""Free test deployment. Do not store uploads on Render's ephemeral filesystem."""

from .render import *  # noqa: F401,F403

MEDIA_ROOT = "/tmp/sankofa-media"
MIDDLEWARE = [*MIDDLEWARE, "apps.core.free_hosting.UploadGuardMiddleware"]  # noqa: F405
STORAGES = {
    **STORAGES,  # noqa: F405
    "default": {"BACKEND": "apps.core.free_hosting.DisabledUploadStorage"},
}

# Fail closed unless durable private storage is explicitly configured.
if env.bool("MEDIA_STORAGE_ENABLED", default=False):  # noqa: F405
    MEDIA_S3_ENDPOINT = env("MEDIA_S3_ENDPOINT")  # noqa: F405
    MEDIA_S3_REGION = env("MEDIA_S3_REGION")  # noqa: F405
    MEDIA_S3_BUCKET = env("MEDIA_S3_BUCKET")  # noqa: F405
    MEDIA_S3_ACCESS_KEY = env("MEDIA_S3_ACCESS_KEY")  # noqa: F405
    MEDIA_S3_SECRET_KEY = env("MEDIA_S3_SECRET_KEY")  # noqa: F405
    MIDDLEWARE.remove("apps.core.free_hosting.UploadGuardMiddleware")
    STORAGES["default"] = {"BACKEND": "apps.core.media_storage.PrivateMediaStorage"}
