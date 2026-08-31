from django.apps import AppConfig


class ProfilesConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "apps.profiles"

    def ready(self):
        # Registers the post_save signal that auto-creates a Profile
        # (with a generated username) for every new User.
        from . import signals  # noqa: F401
