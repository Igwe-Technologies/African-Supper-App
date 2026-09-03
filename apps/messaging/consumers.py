"""WebSocket consumer for real-time 1:1 messaging.

Design: **one WebSocket connection per authenticated user** (not one
per conversation) at `ws/messaging/`. The client dynamically joins/
leaves per-conversation channel-layer groups via `join_conversation`/
`leave_conversation` actions - this lets a single socket cover "I'm
online" presence + typing indicators + live message delivery across
however many conversations the user has open/visible (e.g. the
conversation list screen wants live previews for ALL conversations,
while the open chat screen additionally wants typing indicators for
just the one it's showing).

Client -> server actions (JSON `{"action": "...", ...}`):
  - `join_conversation`    {"conversation_id": "..."}
  - `leave_conversation`   {"conversation_id": "..."}
  - `typing`               {"conversation_id": "...", "is_typing": true}
  - `send_message`         {"conversation_id": "...", "body": "...", "reply_to": "..."?}
                            (text-only; attachments always go through the
                            REST multipart endpoint, then arrive here via
                            the `chat.message` broadcast like any other send)
  - `mark_read`            {"conversation_id": "...", "message_ids": ["..."]}

Server -> client events (JSON `{"type": "...", "payload": {...}}`),
mirroring the `type` values used in realtime.py's group_send calls:
  - `chat.message`, `chat.message_edited`, `chat.message_deleted`,
    `chat.reaction`, `chat.status`, `chat.presence`, `chat.typing`,
    `chat.error`
"""

from __future__ import annotations

from channels.db import database_sync_to_async
from channels.generic.websocket import AsyncJsonWebsocketConsumer
from django.utils import timezone


class MessagingConsumer(AsyncJsonWebsocketConsumer):
    async def connect(self):
        user = self.scope.get("user")
        if user is None or not getattr(user, "is_authenticated", False):
            await self.close(code=4001)
            return

        self.user = user
        self.joined_conversations: set[str] = set()
        await self.accept()
        await self.broadcast_presence_to_partners(True)

    async def disconnect(self, close_code):
        user = getattr(self, "user", None)
        if user is None or not getattr(user, "is_authenticated", False):
            return
        for conversation_id in list(getattr(self, "joined_conversations", set())):
            await self.channel_layer.group_discard(f"conversation.{conversation_id}", self.channel_name)
        await self.broadcast_presence_to_partners(False)

    async def receive_json(self, content, **kwargs):
        action = content.get("action")
        handler = {
            "join_conversation": self._handle_join,
            "leave_conversation": self._handle_leave,
            "typing": self._handle_typing,
            "send_message": self._handle_send_message,
            "mark_read": self._handle_mark_read,
        }.get(action)
        if handler is None:
            await self.send_json({"type": "chat.error", "payload": {"detail": f"Unknown action '{action}'."}})
            return
        try:
            await handler(content)
        except PermissionError as exc:
            await self.send_json({"type": "chat.error", "payload": {"detail": str(exc)}})
        except Exception:  # defensive: never let one bad frame kill the socket
            await self.send_json({"type": "chat.error", "payload": {"detail": "Unexpected error."}})

    # -- action handlers ---------------------------------------------------

    async def _handle_join(self, content):
        conversation_id = content.get("conversation_id")
        await self._ensure_participant(conversation_id)
        await self.channel_layer.group_add(f"conversation.{conversation_id}", self.channel_name)
        self.joined_conversations.add(conversation_id)
        await self.send_json({"type": "chat.joined", "payload": {"conversation_id": conversation_id}})

    async def _handle_leave(self, content):
        conversation_id = content.get("conversation_id")
        await self.channel_layer.group_discard(f"conversation.{conversation_id}", self.channel_name)
        self.joined_conversations.discard(conversation_id)

    async def _handle_typing(self, content):
        conversation_id = content.get("conversation_id")
        is_typing = bool(content.get("is_typing"))
        await self._ensure_participant(conversation_id)
        await self.channel_layer.group_send(
            f"conversation.{conversation_id}",
            {
                "type": "chat.typing",
                "payload": {
                    "conversation_id": conversation_id,
                    "user_id": str(self.user.id),
                    "is_typing": is_typing,
                },
                "sender_channel": self.channel_name,
            },
        )

    async def _handle_send_message(self, content):
        conversation_id = content.get("conversation_id")
        body = (content.get("body") or "").strip()
        if not body:
            await self.send_json({"type": "chat.error", "payload": {"detail": "body must not be empty."}})
            return
        reply_to_id = content.get("reply_to")

        payload = await self._create_text_message(conversation_id, body, reply_to_id)
        if payload is None:
            await self.send_json({"type": "chat.error", "payload": {"detail": "Unable to send message."}})
            return
        await self.channel_layer.group_send(
            f"conversation.{conversation_id}",
            {"type": "chat.message", "payload": payload},
        )

    async def _handle_mark_read(self, content):
        conversation_id = content.get("conversation_id")
        message_ids = content.get("message_ids") or []
        await self._ensure_participant(conversation_id)
        updated = await self._mark_messages_read(conversation_id, message_ids)
        if updated:
            await self.channel_layer.group_send(
                f"conversation.{conversation_id}",
                {
                    "type": "chat.status",
                    "payload": {"message_ids": updated, "status": "read", "user_id": str(self.user.id)},
                },
            )

    # -- group_send event -> client dispatch -------------------------------
    # Channels calls a method named after `type` with dots replaced by
    # underscores for each event received on a joined group.

    async def chat_message(self, event):
        await self.send_json(event)

    async def chat_message_edited(self, event):
        await self.send_json(event)

    async def chat_message_deleted(self, event):
        await self.send_json(event)

    async def chat_reaction(self, event):
        await self.send_json(event)

    async def chat_status(self, event):
        await self.send_json(event)

    async def chat_presence(self, event):
        await self.send_json(event)

    async def chat_typing(self, event):
        # Don't echo a typing event back to the sender's own socket.
        if event.get("sender_channel") == self.channel_name:
            return
        await self.send_json({"type": event["type"], "payload": event["payload"]})

    # -- DB helpers (sync -> async) ------------------------------------------

    @database_sync_to_async
    def _ensure_participant(self, conversation_id):
        from .models import Conversation
        from .permissions import ensure_conversation_participant

        try:
            conversation = Conversation.objects.get(id=conversation_id)
        except Conversation.DoesNotExist:
            raise PermissionError("Conversation not found.")
        try:
            ensure_conversation_participant(conversation, self.user.id)
        except Exception:
            raise PermissionError("Not a participant in this conversation.")
        return conversation

    @database_sync_to_async
    def _set_online(self, is_online: bool):
        from django.db.models import Q

        from apps.profiles.models import Profile

        from .models import Conversation

        Profile.objects.filter(user_id=self.user.id).update(
            is_online=is_online,
            last_seen_at=timezone.now(),
        )
        conversation_ids = list(
            Conversation.objects.filter(Q(user_a_id=self.user.id) | Q(user_b_id=self.user.id)).values_list(
                "id", flat=True
            )
        )
        return conversation_ids

    async def broadcast_presence_to_partners(self, is_online: bool):
        conversation_ids = await self._set_online(is_online)
        for conversation_id in conversation_ids:
            await self.channel_layer.group_send(
                f"conversation.{conversation_id}",
                {
                    "type": "chat.presence",
                    "payload": {"user_id": str(self.user.id), "is_online": is_online},
                },
            )

    @database_sync_to_async
    def _create_text_message(self, conversation_id, body, reply_to_id):
        from apps.profiles.models import Profile

        from .models import Conversation, Message, MessageStatus, MessageType
        from .permissions import can_message, ensure_conversation_participant, is_blocked_either_direction
        from .serializers import MessageSerializer

        try:
            conversation = Conversation.objects.get(id=conversation_id)
        except Conversation.DoesNotExist:
            return None
        try:
            ensure_conversation_participant(conversation, self.user.id)
        except Exception:
            return None

        other_id = conversation.other_user_id(self.user.id)
        if is_blocked_either_direction(self.user.id, other_id):
            return None
        try:
            other_profile = Profile.objects.get(user_id=other_id)
        except Profile.DoesNotExist:
            return None
        if not can_message(self.user.id, other_profile):
            return None

        reply_to = None
        if reply_to_id:
            reply_to = Message.objects.filter(id=reply_to_id, conversation=conversation).first()

        message = Message.objects.create(
            conversation=conversation,
            sender=self.user,
            message_type=MessageType.TEXT,
            body=body,
            reply_to=reply_to,
        )
        MessageStatus.objects.create(message=message, recipient_id=other_id)
        conversation.last_message_at = message.created_at
        conversation.save(update_fields=["last_message_at"])

        return MessageSerializer(message, context={"request": None}).data

    @database_sync_to_async
    def _mark_messages_read(self, conversation_id, message_ids):
        from django.utils import timezone as tz

        from .models import Conversation, MessageStatus
        from .permissions import ensure_conversation_participant

        try:
            conversation = Conversation.objects.get(id=conversation_id)
        except Conversation.DoesNotExist:
            return []
        try:
            ensure_conversation_participant(conversation, self.user.id)
        except Exception:
            return []

        now = tz.now()
        statuses = MessageStatus.objects.filter(
            message_id__in=message_ids,
            message__conversation=conversation,
            recipient_id=self.user.id,
            read_at__isnull=True,
        )
        updated = []
        for message_status in statuses:
            message_status.read_at = now
            if not message_status.delivered_at:
                message_status.delivered_at = now
            message_status.save(update_fields=["read_at", "delivered_at"])
            updated.append(str(message_status.message_id))
        return updated
