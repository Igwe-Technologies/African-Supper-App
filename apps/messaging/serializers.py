"""DRF serializers for apps.messaging (Sprint 4).

Response-shaping notes:
- `MessageSerializer` nests a minimal sender snapshot (id, username,
  display_name, avatar_url) rather than requiring the Flutter client to
  make a second call per message to resolve who sent it.
- Reactions are grouped by emoji with a count + "did I react" flag
  (`reacted_by_me`) rather than a flat list, since that's the shape the
  chat bubble UI actually needs to render (e.g. "👍 3").
- Deleted messages (`is_deleted=True`) still serialize (so the other
  party sees a "This message was deleted" placeholder in-place, not a
  gap in the conversation) but with `body`/attachment stripped.
"""

from __future__ import annotations

from django.contrib.auth import get_user_model
from django.urls import reverse
from rest_framework import serializers

from apps.profiles.models import Profile
from apps.profiles.permissions import can_view_profile, can_view_status, is_blocked_either_direction

from .history import visible_messages
from .models import Attachment, Conversation, Message, MessageStatus, MessageType

User = get_user_model()


class _ParticipantSerializer(serializers.Serializer):
    """Minimal public snapshot of a chat participant, safe to embed
    inside conversation/message payloads without re-running full
    privacy-masking logic (this is intentionally more limited than
    apps.profiles' PublicProfileSerializer - just enough for a chat
    bubble/header: who, avatar, online dot)."""

    user_id = serializers.SerializerMethodField()
    username = serializers.CharField()
    display_name = serializers.CharField()
    avatar_url = serializers.SerializerMethodField()
    is_online = serializers.SerializerMethodField()

    def get_is_online(self, profile):
        request = self.context.get("request")
        return bool(
            request
            and request.user.is_authenticated
            and can_view_status(request.user.id, profile)
            and profile.is_online
        )

    def to_representation(self, instance):
        data = super().to_representation(instance)
        request = self.context.get("request")
        if request and is_blocked_either_direction(request.user.id, instance.user_id):
            data.update(display_name=None, avatar_url=None, is_online=False)
        return data

    def get_user_id(self, profile: Profile):
        return str(profile.user_id)

    def get_avatar_url(self, profile: Profile):
        request = self.context.get("request")
        if (
            not profile.avatar
            or not request
            or not request.user.is_authenticated
            or not profile.user.is_active
            or not can_view_profile(request.user.id, profile)
        ):
            return None
        url = f"/api/v1/profiles/{profile.user_id}/avatar/?v={int(profile.updated_at.timestamp() * 1000)}"
        return request.build_absolute_uri(url) if request else url


class AttachmentSerializer(serializers.ModelSerializer):
    file_url = serializers.SerializerMethodField()
    thumbnail_url = serializers.SerializerMethodField()

    class Meta:
        model = Attachment
        fields = [
            "id",
            "file_url",
            "thumbnail_url",
            "content_type",
            "file_size",
            "file_name",
            "width",
            "height",
            "duration_seconds",
        ]

    def get_file_url(self, attachment: Attachment):
        request = self.context.get("request")
        url = reverse("messaging:attachment-download", args=[attachment.id])
        return request.build_absolute_uri(url) if request else url

    def get_thumbnail_url(self, attachment: Attachment):
        if not attachment.thumbnail:
            return None
        request = self.context.get("request")
        url = reverse("messaging:attachment-download", args=[attachment.id]) + "?thumbnail=true"
        return request.build_absolute_uri(url) if request else url


class ReactionSummarySerializer(serializers.Serializer):
    emoji = serializers.CharField()
    count = serializers.IntegerField()
    reacted_by_me = serializers.BooleanField()


class MessageSerializer(serializers.ModelSerializer):
    # NOTE: `conversation`/`forwarded_from` are declared as explicit
    # CharFields (not the ModelSerializer-inferred PrimaryKeyRelatedField)
    # so `.data` always contains plain strings, never raw UUID objects.
    # This matters beyond REST: this same `.data` dict is also passed
    # directly to `channel_layer.group_send()` (see realtime.py /
    # consumers.py), which serializes messages with msgpack for
    # channels_redis - and msgpack cannot encode a UUID instance
    # (DRF's JSON renderer tolerates it, but msgpack does not).
    conversation = serializers.CharField(source="conversation_id", read_only=True)
    forwarded_from = serializers.CharField(source="forwarded_from_id", read_only=True, allow_null=True)
    sender = serializers.SerializerMethodField()
    attachment = AttachmentSerializer(read_only=True)
    reactions = serializers.SerializerMethodField()
    status = serializers.SerializerMethodField()
    reply_to = serializers.SerializerMethodField()
    is_mine = serializers.SerializerMethodField()
    is_forwarded = serializers.SerializerMethodField()

    class Meta:
        model = Message
        fields = [
            "id",
            "conversation",
            "sender",
            "message_type",
            "body",
            "attachment",
            "reply_to",
            "forwarded_from",
            "is_forwarded",
            "reactions",
            "status",
            "is_mine",
            "is_deleted",
            "edited_at",
            "created_at",
        ]

    def to_representation(self, instance):
        data = super().to_representation(instance)
        if instance.is_deleted:
            data.update(body="", attachment=None, reply_to=None, forwarded_from=None)
        return data

    def _viewer_id(self):
        request = self.context.get("request")
        return str(request.user.id) if request and request.user.is_authenticated else None

    def get_is_forwarded(self, message: Message):
        return not message.is_deleted and bool(message.forwarded_from_id or message.forwarded_from_group)

    def get_is_mine(self, message: Message):
        return str(message.sender_id) == self._viewer_id()

    def get_sender(self, message: Message):
        try:
            profile = message.sender.profile
        except Profile.DoesNotExist:
            return {
                "user_id": str(message.sender_id),
                "username": "",
                "display_name": "",
                "avatar_url": None,
                "is_online": False,
            }
        return _ParticipantSerializer(profile, context=self.context).data

    def get_reactions(self, message: Message):
        if message.is_deleted:
            return []
        viewer_id = self._viewer_id()
        summary: dict[str, dict] = {}
        for reaction in message.reactions.all():
            entry = summary.setdefault(
                reaction.emoji, {"emoji": reaction.emoji, "count": 0, "reacted_by_me": False}
            )
            entry["count"] += 1
            if str(reaction.user_id) == viewer_id:
                entry["reacted_by_me"] = True
        return list(summary.values())

    def get_status(self, message: Message):
        """Delivery/read status as seen by the *other* participant. Only
        meaningful when the viewer is the sender (you don't need to see
        your own read receipt on messages someone sent you)."""
        if str(message.sender_id) != self._viewer_id():
            return None
        statuses = list(message.statuses.all())
        if not statuses:
            return "sent"
        if all(s.read_at for s in statuses):
            return "read"
        if all(s.delivered_at for s in statuses):
            return "delivered"
        return "sent"

    def get_reply_to(self, message: Message):
        if not message.reply_to_id:
            return None
        original = message.reply_to
        if (
            original.is_deleted
            or not visible_messages(Message.objects.filter(pk=original.pk), self._viewer_id()).exists()
        ):
            return {"id": str(original.id), "deleted": True}
        return {
            "id": str(original.id),
            "body": original.body[:200],
            "message_type": original.message_type,
            "sender_id": str(original.sender_id),
        }


class ConversationSerializer(serializers.ModelSerializer):
    other_participant = serializers.SerializerMethodField()
    last_message = serializers.SerializerMethodField()
    unread_count = serializers.SerializerMethodField()

    class Meta:
        model = Conversation
        fields = ["id", "other_participant", "last_message", "unread_count", "last_message_at", "created_at"]

    last_message_at = serializers.SerializerMethodField()

    def get_last_message_at(self, conversation):
        if not hasattr(conversation, "visible_message_at"):
            return (
                visible_messages(conversation.messages.all(), self._viewer_id())
                .order_by("-created_at")
                .values_list("created_at", flat=True)
                .first()
            )
        return conversation.visible_message_at

    def _viewer_id(self):
        request = self.context.get("request")
        return str(request.user.id)

    def get_other_participant(self, conversation: Conversation):
        other_id = conversation.other_user_id(self._viewer_id())
        try:
            other = (
                conversation.user_a if str(conversation.user_a_id) == str(other_id) else conversation.user_b
            )
            profile = other.profile
        except Profile.DoesNotExist:
            return None
        return _ParticipantSerializer(profile, context=self.context).data

    def get_last_message(self, conversation: Conversation):
        last = (
            visible_messages(conversation.messages.all(), self._viewer_id()).order_by("-created_at").first()
        )
        if not last:
            return None
        return MessageSerializer(last, context=self.context).data

    def get_unread_count(self, conversation: Conversation):
        viewer_id = self._viewer_id()
        return MessageStatus.objects.filter(
            message__in=visible_messages(conversation.messages.filter(is_deleted=False), viewer_id),
            recipient_id=viewer_id,
            read_at__isnull=True,
        ).count()


class CompactConversationSerializer(ConversationSerializer):
    def get_last_message(self, conversation):
        if not conversation.visible_message_at:
            return None
        return {
            "body": "" if conversation.visible_message_deleted else conversation.visible_message_preview,
            "is_deleted": conversation.visible_message_deleted,
            "message_type": conversation.visible_message_type,
        }

    def get_unread_count(self, conversation):
        return conversation.visible_unread


class SendMessageSerializer(serializers.Serializer):
    """Validates the body of POST /messaging/conversations/{id}/messages/
    (text-only send; attachments use a separate multipart endpoint)."""

    message_type = serializers.ChoiceField(choices=[MessageType.TEXT], default=MessageType.TEXT)
    body = serializers.CharField(max_length=4000, required=False, allow_blank=True)
    reply_to = serializers.UUIDField(required=False, allow_null=True)
    forwarded_from = serializers.UUIDField(required=False, allow_null=True)
    client_id = serializers.UUIDField(required=False, allow_null=True)

    def validate(self, attrs):
        if (
            attrs.get("message_type", MessageType.TEXT) == MessageType.TEXT
            and not attrs.get("body", "").strip()
        ):
            raise serializers.ValidationError({"body": "Text messages must have a non-empty body."})
        return attrs


class EditMessageSerializer(serializers.Serializer):
    body = serializers.CharField(max_length=4000, allow_blank=False)


class ReactSerializer(serializers.Serializer):
    emoji = serializers.CharField(max_length=16, allow_blank=False)


class ForwardMessageSerializer(serializers.Serializer):
    """Forwards a message to one or more recipients by user_id (not
    conversation_id) - the target 1:1 conversation is looked up/created
    per recipient, so the caller doesn't need to already have an open
    conversation with everyone they forward to."""

    recipient_user_ids = serializers.ListField(
        child=serializers.UUIDField(), allow_empty=False, max_length=20
    )
