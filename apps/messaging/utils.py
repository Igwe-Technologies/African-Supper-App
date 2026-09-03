"""Shared helpers for apps.messaging (validation, media constraints).

Centralized here so both the REST attachment-upload view and any future
alternate upload path (e.g. a resumable upload endpoint) enforce the
exact same limits - never duplicated inline in a view.
"""

from __future__ import annotations

from apps.messaging.models import MessageType

# Per docs/security.md "Secure File Uploads": allow-list content types
# explicitly rather than trying to block a deny-list, and cap size per
# media type. Voice notes/documents get a larger cap than images since
# they're expected to be short recordings / normal file sizes, not
# large videos.
MAX_IMAGE_BYTES = 8 * 1024 * 1024  # 8MB
MAX_VIDEO_BYTES = 50 * 1024 * 1024  # 50MB
MAX_DOCUMENT_BYTES = 20 * 1024 * 1024  # 20MB
MAX_VOICE_NOTE_BYTES = 10 * 1024 * 1024  # 10MB

ALLOWED_IMAGE_TYPES = {"image/jpeg", "image/png", "image/webp", "image/gif"}
ALLOWED_VIDEO_TYPES = {"video/mp4", "video/webm", "video/quicktime"}
ALLOWED_DOCUMENT_TYPES = {
    "application/pdf",
    "application/msword",
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    "application/vnd.ms-excel",
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    "text/plain",
    "application/zip",
}
ALLOWED_VOICE_NOTE_TYPES = {"audio/mpeg", "audio/mp4", "audio/webm", "audio/ogg", "audio/wav", "audio/aac"}

_RULES = {
    MessageType.IMAGE: (ALLOWED_IMAGE_TYPES, MAX_IMAGE_BYTES),
    MessageType.VIDEO: (ALLOWED_VIDEO_TYPES, MAX_VIDEO_BYTES),
    MessageType.DOCUMENT: (ALLOWED_DOCUMENT_TYPES, MAX_DOCUMENT_BYTES),
    MessageType.VOICE_NOTE: (ALLOWED_VOICE_NOTE_TYPES, MAX_VOICE_NOTE_BYTES),
}


class AttachmentValidationError(ValueError):
    pass


def validate_attachment(message_type: str, content_type: str, size: int) -> None:
    """Raises AttachmentValidationError with a user-facing message if the
    given content_type/size isn't allowed for message_type."""
    rules = _RULES.get(message_type)
    if rules is None:
        raise AttachmentValidationError("Unsupported message type for attachments.")
    allowed_types, max_bytes = rules
    if content_type not in allowed_types:
        raise AttachmentValidationError(
            f"Unsupported file type '{content_type}' for {message_type} messages."
        )
    if size > max_bytes:
        max_mb = max_bytes / (1024 * 1024)
        raise AttachmentValidationError(f"File too large - max {max_mb:.0f}MB for {message_type} messages.")


def build_thumbnail(image_file, max_dimension: int = 320):
    """Generates a small JPEG thumbnail (longest side <= max_dimension)
    from an uploaded image file, for low-bandwidth-friendly previews.
    Returns a Django-compatible ContentFile, or None if Pillow can't
    decode the input (never fails the whole upload over a thumbnail).
    """
    from io import BytesIO

    from django.core.files.base import ContentFile
    from PIL import Image, UnidentifiedImageError

    try:
        image_file.seek(0)
        img = Image.open(image_file)
        img = img.convert("RGB")
        img.thumbnail((max_dimension, max_dimension))
        buffer = BytesIO()
        img.save(buffer, format="JPEG", quality=70)
        buffer.seek(0)
        return ContentFile(buffer.read(), name="thumb.jpg")
    except (UnidentifiedImageError, OSError, ValueError):
        return None
    finally:
        try:
            image_file.seek(0)
        except Exception:
            pass
