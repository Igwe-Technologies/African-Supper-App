"""Private inbox invalidations. REST remains the durable source."""

import asyncio
import logging

from asgiref.sync import async_to_sync
from channels.layers import get_channel_layer
from django.db import transaction
from django.utils import timezone

from .models import Notification

logger = logging.getLogger(__name__)


def inbox_group(user_id):
    return f"notifications.{user_id}"


def invalidate_inboxes(recipients):
    if not recipients:
        return

    async def dispatch(layer):
        async def send(user_id):
            await asyncio.wait_for(
                layer.group_send(inbox_group(user_id), {"type": "inbox.changed"}), timeout=2
            )

        results = await asyncio.gather(*(send(user_id) for user_id in recipients), return_exceptions=True)
        if any(isinstance(result, Exception) for result in results):
            logger.warning("Inbox realtime unavailable; clients can sync over HTTP.")

    def publish():
        layer = get_channel_layer()
        if layer is not None:
            async_to_sync(dispatch)(layer)

    transaction.on_commit(publish)


def invalidate_inbox(user_id):
    invalidate_inboxes([user_id])


def mark_inbox_read(user_id, **scope):
    count = Notification.objects.filter(user_id=user_id, read_at__isnull=True, **scope).update(
        read_at=timezone.now()
    )
    if count:
        invalidate_inbox(user_id)
    return count
