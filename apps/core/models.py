"""Shared abstract base models used across every domain app.

Keeping these primitives in `apps.core` avoids duplicating boilerplate
(UUID primary keys, created/updated timestamps, soft delete) across the
20+ modules of the platform, and gives us one place to evolve auditing
behaviour later (e.g. adding a `created_by` field for admin actions).
"""

import uuid

from django.db import models


class UUIDModel(models.Model):
    """Base model using a UUID primary key instead of an auto-increment int.

    UUIDs are preferred for public-facing identifiers (users, transactions,
    orders, etc.) because they don't leak sequential information (e.g.
    "how many users/orders exist") and are safe to generate client-side
    or across distributed services if a module is later extracted.
    """

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)

    class Meta:
        abstract = True


class TimeStampedModel(models.Model):
    """Adds created_at / updated_at audit timestamps."""

    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        abstract = True


class SoftDeleteModel(models.Model):
    """Marks a record as deleted without physically removing it.

    Financial and social data should generally be soft-deleted so that
    audit trails, ledgers and moderation history remain intact.
    """

    is_deleted = models.BooleanField(default=False)
    deleted_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        abstract = True

    def soft_delete(self):
        from django.utils import timezone

        self.is_deleted = True
        self.deleted_at = timezone.now()
        self.save(update_fields=["is_deleted", "deleted_at"])


class BaseModel(UUIDModel, TimeStampedModel):
    """Convenience combination of UUID PK + timestamps for most domain models."""

    class Meta:
        abstract = True
