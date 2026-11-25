"""Content count updates through the existing authenticated inbox socket."""

import asyncio
import logging

from asgiref.sync import async_to_sync
from channels.layers import get_channel_layer
from django.db import transaction
from redis.exceptions import RedisError

logger = logging.getLogger(__name__)


def post_group(ident):
    return f"echo.{ident}"


def publish_repost_change(ident):
    def notify():
        layer = get_channel_layer()
        if layer is not None:
            try:
                async_to_sync(asyncio.wait_for)(
                    layer.group_send(post_group(ident), {"type": "echo.changed", "id": str(ident)}),
                    timeout=2,
                )
            except (OSError, TimeoutError, RuntimeError, RedisError):
                logger.warning("Echo update unavailable. Clients can refresh over HTTP.")

    transaction.on_commit(notify)
