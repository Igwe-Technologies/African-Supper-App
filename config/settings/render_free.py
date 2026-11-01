"""Free test deployment. Do not store uploads on Render's ephemeral filesystem."""

from .render import *  # noqa: F401,F403

MEDIA_ROOT = "/tmp/sankofa-media"
MIDDLEWARE = [*MIDDLEWARE, "apps.core.free_hosting.UploadGuardMiddleware"]  # noqa: F405
STORAGES = {
    **STORAGES,  # noqa: F405
    "default": {"BACKEND": "apps.core.free_hosting.DisabledUploadStorage"},
}
