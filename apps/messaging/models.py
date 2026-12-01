"""One-to-one messaging models (Sprint 4 / Epic 4).

Design notes:
- `Conversation` represents a 1:1 chat between exactly two users
  (`user_a`, `user_b`). Group chat is explicitly out of scope for this
  sprint (see apps.groups, a separate future module) - a real-time
  "who can message whom" check still reuses apps.profiles.permissions.
  `user_a`/`user_b` are stored in a canonical order (lower UUID first)
  so a unique constraint can prevent duplicate 1:1 conversations
  between the same pair regardless of who initiated it - see
  `get_or_create_direct_conversation()`.
- `Message` supports rich content types (text/image/video/document/
  voice note) via `MessageType` + an optional `Attachment`. `reply_to`
  is a self-FK for quoted replies. `forwarded_from` tracks the original
  message when a message is forwarded (so the UI can show "Forwarded"
  and, if still accessible, a link back to the source).
- Edits do not create new rows - `Message.body`/`edited_at` are updated
  in place, matching the "read receipts still apply to the same
  message" mental model used by WhatsApp/Telegram/Signal. `is_deleted`
  is a soft delete (message stays for the other party as
  "This message was deleted" unless deleted-for-me only - see
  `DeletedForUser`).
- `MessageStatus` is a per-recipient delivery/read tracking row (not
  just two booleans on `Message`) so a 1:1 chat can extend cleanly to
  multi-recipient (group) delivery tracking later without a schema
  rewrite - even though today there's always exactly one "other"
  recipient per message in a 1:1 conversation.
- `MessageReaction` is a (message, user, emoji) unique row - one
  reaction per user per message (changing your reaction replaces the
  emoji rather than stacking multiple reactions from the same user,
  matching WhatsApp/Telegram behavior).
- All media (image/video/document/voice note) is stored as an
  `Attachment` row with metadata (mime type, size, duration for
  audio/video, width/height for images) so the Flutter client can
  render adaptive UI (e.g. show a play button + duration for voice
  notes without downloading the file first) - this is also the anchor
  point for the "optimize media for low-bandwidth users" requirement:
  `thumbnail` is a small preview generated at upload time, so chat
  lists/bubbles can show a lightweight preview before (or instead of)
  loading the full-resolution file.
"""

from __future__ import annotations

import uuid

from django.conf import settings
from django.db import models

from apps.core.models import TimeStampedModel


def _canonical_pair(user_a_id, user_b_id):
    """Returns (lower, higher) UUID ordering so a unique constraint can
    prevent duplicate 1:1 conversations regardless of call order."""
    a, b = str(user_a_id), str(user_b_id)
    return (user_a_id, user_b_id) if a <= b else (user_b_id, user_a_id)


class Conversation(TimeStampedModel):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)

    user_a = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="conversations_as_a",
    )
    user_b = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="conversations_as_b",
    )

    # Denormalized pointer to the latest message, updated on every send,
    # so the conversation list can be rendered/sorted with a single query
    # (no N+1 "fetch the last message per conversation" subqueries).
    last_message_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ["-last_message_at", "-created_at"]
        constraints = [
            models.UniqueConstraint(fields=["user_a", "user_b"], name="unique_direct_conversation"),
            models.CheckConstraint(
                condition=~models.Q(user_a=models.F("user_b")),
                name="conversation_participants_distinct",
            ),
        ]
        indexes = [
            models.Index(fields=["user_a", "user_b"]),
            models.Index(fields=["-last_message_at"]),
        ]

    def other_user_id(self, viewer_id):
        return self.user_b_id if str(self.user_a_id) == str(viewer_id) else self.user_a_id

    @classmethod
    def get_or_create_direct(cls, user_a_id, user_b_id) -> "Conversation":
        lo, hi = _canonical_pair(user_a_id, user_b_id)
        conversation, _ = cls.objects.get_or_create(user_a_id=lo, user_b_id=hi)
        return conversation


class MessageType(models.TextChoices):
    TEXT = "text", "Text"
    IMAGE = "image", "Image"
    VIDEO = "video", "Video"
    DOCUMENT = "document", "Document"
    VOICE_NOTE = "voice_note", "Voice Note"


class Message(TimeStampedModel):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)

    conversation = models.ForeignKey(
        Conversation,
        on_delete=models.CASCADE,
        related_name="messages",
    )
    sender = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="sent_messages",
    )

    message_type = models.CharField(max_length=12, choices=MessageType.choices, default=MessageType.TEXT)

    # Text body: the message text itself for TEXT messages, or an
    # optional caption for media messages. Emoji are just unicode
    # characters within this field - no special server-side handling is
    # needed (the Flutter client renders them natively); kept generous
    # at 4000 chars to comfortably hold emoji-heavy messages.
    body = models.CharField(max_length=4000, blank=True, default="")

    reply_to = models.ForeignKey(
        "self",
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name="replies",
    )
    forwarded_from = models.ForeignKey(
        "self",
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name="forwards",
    )

    client_id = models.UUIDField(null=True, blank=True, editable=False)
    forwarded_from_group = models.BooleanField(default=False)
    edited_at = models.DateTimeField(null=True, blank=True)
    is_deleted = models.BooleanField(default=False)
    deleted_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ["created_at"]
        constraints = [
            models.UniqueConstraint(
                fields=["conversation", "sender", "client_id"], name="unique_direct_client_message"
            )
        ]
        indexes = [
            models.Index(fields=["conversation", "created_at"]),
            models.Index(fields=["sender"]),
        ]

    def soft_delete(self):
        from django.utils import timezone

        self.is_deleted = True
        self.deleted_at = timezone.now()
        self.body = ""
        self.save(update_fields=["is_deleted", "deleted_at", "body"])
        attachment = getattr(self, "attachment", None)
        if attachment:
            # Forwarded copies keep independent rows; don't break their storage references.
            for field in ("file", "thumbnail"):
                stored = getattr(attachment, field)
                if (
                    stored
                    and not Attachment.objects.exclude(pk=attachment.pk)
                    .filter(**{field: stored.name})
                    .exists()
                ):
                    stored.delete(save=False)
            attachment.delete()


class DeletedForUser(TimeStampedModel):
    """Delete-for-me-only: hides a message from one participant's view
    without affecting the other party (unlike `Message.soft_delete`,
    which is "delete for everyone"). A unique (message, user) row means
    "this user has hidden this message locally"."""

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    message = models.ForeignKey(Message, on_delete=models.CASCADE, related_name="deleted_for")
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="+")

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["message", "user"], name="unique_deleted_for_user"),
        ]


class Attachment(TimeStampedModel):
    """Media/file attached to a message (image, video, document, voice
    note). One-to-one with Message (a message has at most one
    attachment; captions live on `Message.body`).

    `thumbnail` is a small preview image (generated for image/video
    attachments at upload time) intended to be downloaded/rendered
    first in low-bandwidth conditions, with the full `file` fetched
    lazily/on-demand - see docs/architecture.md's "optimize media for
    low-bandwidth users" requirement.
    """

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    message = models.OneToOneField(Message, on_delete=models.CASCADE, related_name="attachment")

    file = models.FileField(upload_to="messages/%Y/%m/")
    thumbnail = models.ImageField(upload_to="messages/thumbnails/%Y/%m/", null=True, blank=True)

    content_type = models.CharField(max_length=100)
    file_size = models.PositiveIntegerField(help_text="Size in bytes")
    file_name = models.CharField(max_length=255, blank=True, default="")

    # Populated for image/video (pixel dimensions) and audio/video
    # (duration) attachments; left null/0 for documents.
    width = models.PositiveIntegerField(null=True, blank=True)
    height = models.PositiveIntegerField(null=True, blank=True)
    duration_seconds = models.PositiveIntegerField(null=True, blank=True)


class MessageStatus(TimeStampedModel):
    """Per-recipient delivery/read tracking for a message.

    Modeled as its own row (rather than two booleans on Message) so a
    single message can eventually have multiple recipients (group
    chat) without a schema change - today, in 1:1 messaging, there is
    always exactly one MessageStatus row per message (for the
    non-sender participant).
    """

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    message = models.ForeignKey(Message, on_delete=models.CASCADE, related_name="statuses")
    recipient = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="+")

    delivered_at = models.DateTimeField(null=True, blank=True)
    read_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["message", "recipient"], name="unique_message_status_per_recipient"
            ),
        ]
        indexes = [
            models.Index(fields=["message", "recipient"]),
        ]


class MessageReaction(TimeStampedModel):
    """A single emoji reaction from one user on one message. Re-reacting
    with a different emoji replaces the existing reaction (see
    `apps.messaging.views.ReactionView`), matching common chat-app UX."""

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    message = models.ForeignKey(Message, on_delete=models.CASCADE, related_name="reactions")
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="+")
    emoji = models.CharField(max_length=16)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["message", "user"], name="unique_reaction_per_user_per_message"),
        ]


class ConversationClear(TimeStampedModel):
    """Personal history cutoff. New messages can make the chat visible again."""

    conversation = models.ForeignKey(Conversation, on_delete=models.CASCADE, related_name="clearances")
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="+")
    cleared_at = models.DateTimeField()

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["conversation", "user"], name="unique_conversation_clear")
        ]
