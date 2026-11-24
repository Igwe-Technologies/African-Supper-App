"""Personal chat visibility is shared by history, downloads and live events."""

from django.db import transaction
from django.db.models import Exists, OuterRef
from django.db.models.functions import Coalesce
from django.utils import timezone

from .models import Conversation, ConversationClear, MessageStatus


def visible_messages(messages, viewer_id):
    cleared = ConversationClear.objects.filter(
        conversation_id=OuterRef("conversation_id"),
        user_id=viewer_id,
        cleared_at__gte=OuterRef("created_at"),
    )
    return messages.exclude(Exists(cleared)).exclude(deleted_for__user_id=viewer_id)


@transaction.atomic
def mark_read(conversation, viewer_id, message_ids=None):
    from .permissions import conversation_is_blocked

    Conversation.objects.select_for_update().get(pk=conversation.pk)
    if conversation_is_blocked(conversation):
        return []
    messages = conversation.messages.filter(is_deleted=False)
    if message_ids is not None:
        messages = messages.filter(pk__in=message_ids)
    messages = visible_messages(messages, viewer_id)
    statuses = MessageStatus.objects.filter(
        message__in=messages, recipient_id=viewer_id, read_at__isnull=True
    )
    ids = list(statuses.select_for_update().order_by("pk").values_list("message_id", flat=True))
    if ids:
        now = timezone.now()
        statuses.filter(message_id__in=ids).update(read_at=now, delivered_at=Coalesce("delivered_at", now))
    from apps.notifications.realtime import mark_inbox_read

    # The inbox and in-chat receipts can be updated from different devices.
    mark_inbox_read(viewer_id, target_type="message", target_id__in=messages.values("pk"))
    return [str(ident) for ident in ids]


def focused_messages(messages, target_id):
    from django.shortcuts import get_object_or_404
    from rest_framework.serializers import UUIDField

    return [get_object_or_404(messages, pk=UUIDField().run_validation(target_id))]
