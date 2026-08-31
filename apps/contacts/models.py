"""Contact / address-book model (Sprint 3).

Per database.md: Contact(owner_id, contact_user_id, alias, is_blocked,
created_at), unique(owner_id, contact_user_id). `is_blocked` here is
kept for backward-compat with the original database.md sketch, but the
authoritative block relationship now lives in
`apps.profiles.models.BlockedUser` (a block is a stronger,
account-wide signal reused by profile-privacy and future messaging/
calls checks - see apps.profiles.permissions); this field is retained
as a legacy per-contact mute-like flag but blocking should go through
`apps.profiles`'s block endpoints, which also clean up any existing
Contact row (see apps.profiles.views.BlockUserView).
"""

import uuid

from django.conf import settings
from django.db import models

from apps.core.models import TimeStampedModel


class Contact(TimeStampedModel):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)

    owner = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="contacts",
    )
    contact_user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="contact_of",
    )
    alias = models.CharField(max_length=50, blank=True)
    is_blocked = models.BooleanField(default=False)

    class Meta:
        ordering = ["alias", "-created_at"]
        constraints = [
            models.UniqueConstraint(fields=["owner", "contact_user"], name="unique_contact_pair"),
            models.CheckConstraint(
                condition=~models.Q(owner=models.F("contact_user")),
                name="cannot_add_self_as_contact",
            ),
        ]
        indexes = [
            models.Index(fields=["owner", "contact_user"]),
        ]

    def __str__(self):
        return f"{self.owner_id} -> {self.contact_user_id}"
