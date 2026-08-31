"""Auto-create a Profile (with a generated username) whenever a User is
created, so every account has a discoverable public profile from the
moment registration completes - no separate "set up your profile" step
is required before a user is searchable/messageable.
"""

from django.conf import settings
from django.db.models.signals import post_save
from django.dispatch import receiver

from .models import Profile
from .utils import generate_unique_username


@receiver(post_save, sender=settings.AUTH_USER_MODEL)
def create_profile_for_new_user(sender, instance, created, **kwargs):
    if not created:
        return
    Profile.objects.get_or_create(
        user=instance,
        defaults={
            "username": generate_unique_username(instance.phone_number),
            "country_id": instance.country_id,
        },
    )
