"""Access-control helpers for apps.messaging.

Reuses apps.profiles.permissions as the single source of truth for
"can user A message user B" (privacy settings + blocking), per
/docs/security.md's row-level-checks guidance - never re-implemented
here.
"""

from __future__ import annotations

from django.contrib.auth import get_user_model
from rest_framework.exceptions import PermissionDenied

from apps.profiles.models import Profile
from apps.profiles.permissions import can_message, is_blocked_either_direction

from .models import Conversation

User = get_user_model()


def ensure_can_message(sender_id, recipient_id) -> None:
    """Raises PermissionDenied if sender_id may not message recipient_id
    (blocked either direction, or recipient's message_permission privacy
    setting disallows it)."""
    if str(sender_id) == str(recipient_id):
        raise PermissionDenied("You cannot message yourself.")
    try:
        recipient_profile = Profile.objects.get(user_id=recipient_id)
    except Profile.DoesNotExist:
        raise PermissionDenied("Recipient not found.")
    if not can_message(sender_id, recipient_profile):
        raise PermissionDenied("You are not allowed to message this user.")


def ensure_conversation_participant(conversation: Conversation, user_id) -> None:
    if str(conversation.user_a_id) != str(user_id) and str(conversation.user_b_id) != str(user_id):
        raise PermissionDenied("You are not a participant in this conversation.")


def conversation_is_blocked(conversation: Conversation) -> bool:
    return is_blocked_either_direction(conversation.user_a_id, conversation.user_b_id)
