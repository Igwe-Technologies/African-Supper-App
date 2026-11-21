"""Profile, privacy, and block-list models for Sprint 3 (Epic 3).

Design notes:
- `Profile` is a strict 1:1 extension of `User` (see database.md) - kept
  separate from `User` itself so identity/auth concerns (apps.
  authentication/apps.users) stay decoupled from social/public-facing
  profile data, matching the modular-monolith boundary already
  established in Sprint 0/1.
- `username` lives here (not on `User`) because it's a public-facing
  handle, not an auth credential - phone number remains the login
  identifier (`USERNAME_FIELD`) per the Africa-first decision in
  decisions.md. Usernames are unique, lowercase-normalized, 3-20 chars,
  alphanumeric + underscore, so users are discoverable by handle without
  exposing their phone number.
- Privacy is modeled as three independent `PrivacyLevel` choices (one
  per surface: profile visibility, status/last-seen visibility, and who
  can message/call) rather than one blanket "public/private" toggle,
  because the sprint brief explicitly requires separate controls for
  "who can message me", "who can see my profile", "who can see my
  status", and "who can call me".
- `BlockedUser` is a directional relationship (blocker -> blocked); a
  block always overrides every other privacy setting (see
  apps.profiles.permissions).
"""

import re
import uuid

from django.conf import settings
from django.core.validators import RegexValidator
from django.db import models

from apps.core.models import TimeStampedModel

USERNAME_RE = re.compile(r"^[a-z0-9_]{3,20}$")
username_validator = RegexValidator(
    regex=USERNAME_RE,
    message="Usernames must be 3-20 characters: lowercase letters, numbers, and underscores only.",
)


class PrivacyLevel(models.TextChoices):
    """Who may access a given surface (profile / status / messaging / calls)."""

    EVERYONE = "everyone", "Everyone"
    CONTACTS = "contacts", "My contacts only"
    NOBODY = "nobody", "Nobody"


class Profile(TimeStampedModel):
    """Public-facing profile data - 1:1 with User (see database.md)."""

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)

    user = models.OneToOneField(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="profile",
    )

    username = models.CharField(
        max_length=20,
        unique=True,
        validators=[username_validator],
        help_text="Public, unique handle. Lowercase letters, numbers, underscores. 3-20 chars.",
    )
    display_name = models.CharField(max_length=50, blank=True)
    bio = models.CharField(max_length=160, blank=True)
    avatar = models.ImageField(upload_to="avatars/%Y/%m/", blank=True, null=True)

    # Location fields. `country` mirrors User.country for query
    # convenience/denormalization (both may legitimately differ, e.g. a
    # traveling user); `location_text` is a free-form city/area string
    # rather than lat/lng, since precise geolocation is out of scope for
    # this sprint and free text is enough for display purposes.
    country = models.ForeignKey(
        "country_config.Country",
        on_delete=models.SET_NULL,
        related_name="profiles",
        null=True,
        blank=True,
    )
    location_text = models.CharField(max_length=100, blank=True)

    # Online / presence tracking. `last_seen_at` is updated by a
    # lightweight "touch" call from the client (or any authenticated
    # request, see apps.profiles.middleware) rather than requiring a
    # dedicated WebSocket connection, since the real-time messaging
    # infrastructure (Django Channels) isn't introduced until Sprint 4.
    is_online = models.BooleanField(default=False)
    last_seen_at = models.DateTimeField(null=True, blank=True)

    discoverable_by_phone = models.BooleanField(default=False)
    allow_followers = models.BooleanField(default=True)

    # --- Privacy settings (US: message/profile/status/call controls) ---
    profile_visibility = models.CharField(
        max_length=10, choices=PrivacyLevel.choices, default=PrivacyLevel.CONTACTS
    )
    status_visibility = models.CharField(
        max_length=10, choices=PrivacyLevel.choices, default=PrivacyLevel.NOBODY
    )
    message_permission = models.CharField(
        max_length=10, choices=PrivacyLevel.choices, default=PrivacyLevel.EVERYONE
    )
    call_permission = models.CharField(
        max_length=10, choices=PrivacyLevel.choices, default=PrivacyLevel.CONTACTS
    )

    class Meta:
        ordering = ["-created_at"]
        indexes = [
            models.Index(fields=["username"]),
        ]

    def __str__(self):
        return f"@{self.username}"


class BlockedUser(TimeStampedModel):
    """Directional block: `blocker` has blocked `blocked`.

    A block is the strongest privacy signal in the system - it always
    overrides `profile_visibility`/`status_visibility`/
    `message_permission`/`call_permission`, and also implicitly removes
    any existing Contact relationship from the blocker's perspective
    (see apps.contacts.services).
    """

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)

    blocker = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="blocked_users",
    )
    blocked = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="blocked_by",
    )

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["blocker", "blocked"], name="unique_block_pair"),
            models.CheckConstraint(
                condition=~models.Q(blocker=models.F("blocked")),
                name="cannot_block_self",
            ),
        ]
        indexes = [
            models.Index(fields=["blocker", "blocked"]),
        ]

    def __str__(self):
        return f"{self.blocker_id} blocked {self.blocked_id}"


class DeletionRequest(TimeStampedModel):
    user = models.OneToOneField(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    requested_at = models.DateTimeField(auto_now_add=True)
    processed_at = models.DateTimeField(null=True, blank=True)


class FamilyLink(TimeStampedModel):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    guardian = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="family_children"
    )
    child = models.OneToOneField(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="family_guardian"
    )
    accepted = models.BooleanField(default=False)
    contacts_only = models.BooleanField(default=True)
    groups_allowed = models.BooleanField(default=False)
    purchases_allowed = models.BooleanField(default=False)
