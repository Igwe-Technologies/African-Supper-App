"""Bridges REST-triggered events (new message, edit, delete, reaction,
delivery/read status) into the Channels layer group for a conversation,
so a WebSocket-connected client on the other end sees the update live
without polling.

Every conversation has its own channel-layer group named
`conversation.<id>`; both participants' consumers join that group on
connect (see consumers.py). Sending is done via
`channels.layers.get_channel_layer()` + `async_to_sync(...).group_send`
because these helpers are called from synchronous DRF views.

Kept as a separate module (rather than inlined in views.py) so the
WebSocket consumer can also import these same functions for the one
event it originates itself (typing indicators don't touch the DB, so
they're sent directly from the consumer instead - see consumers.py).
"""

from __future__ import annotations

import logging

from asgiref.sync import async_to_sync
from channels.layers import get_channel_layer
from django.db import transaction

from .models import Conversation


def _group_name(conversation_id) -> str:
    return f"conversation.{conversation_id}"


def _send(conversation_id, event: dict) -> None:
    layer = get_channel_layer()
    if layer is None:
        return  # e.g. channel layer not configured in a given test context

    def publish():
        try:
            async_to_sync(layer.group_send)(_group_name(conversation_id), event)
        except Exception:
            # Durable messages remain available via REST; do not turn a committed send into a 500/retry duplicate.
            logging.getLogger(__name__).error("Realtime publication unavailable; use history sync")

    transaction.on_commit(publish)


def broadcast_new_message(conversation: Conversation, message_payload: dict, *, exclude_user_id) -> None:
    _send(
        conversation.id,
        {"type": "chat.message", "message_id": message_payload["id"]},
    )


def broadcast_message_edited(conversation: Conversation, message_payload: dict) -> None:
    _send(conversation.id, {"type": "chat.message_edited", "message_id": message_payload["id"]})


def broadcast_message_deleted(conversation: Conversation, message_id: str) -> None:
    _send(conversation.id, {"type": "chat.message_deleted", "payload": {"message_id": message_id}})


def broadcast_message_reaction(conversation: Conversation, message_payload: dict) -> None:
    _send(conversation.id, {"type": "chat.reaction", "message_id": message_payload["id"]})


def broadcast_status_update(
    conversation: Conversation, message_ids: list[str], status: str, *, reader_id: str
) -> None:
    _send(
        conversation.id,
        {
            "type": "chat.status",
            "payload": {"message_ids": message_ids, "status": status, "user_id": reader_id},
        },
    )


def broadcast_presence(conversation_id, user_id: str, is_online: bool) -> None:
    _send(
        conversation_id,
        {"type": "chat.presence", "payload": {"user_id": user_id, "is_online": is_online}},
    )
