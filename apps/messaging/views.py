"""REST API views for apps.messaging (Sprint 4 / Epic 4).

Real-time delivery (new message push, typing indicators, presence) is
handled by the WebSocket consumer (see consumers.py) - these REST
endpoints cover conversation/message history, sending (including
attachments), edit/delete/forward/react, and search, all of which also
need to work over plain HTTP (e.g. initial history load, or a client
that's momentarily disconnected from the socket).

Every view that touches a conversation/message re-validates that the
requesting user is a participant (`ensure_conversation_participant`)
and that neither party has blocked the other - never relies solely on
`permission_classes`, per security.md's row-level-check guidance.
"""

from __future__ import annotations

from django.contrib.auth import get_user_model
from django.db import transaction
from django.db.models import Count, Exists, F, OuterRef, Q, Subquery
from django.db.models.functions import Coalesce, Substr
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework import serializers as validation
from rest_framework import status
from rest_framework.exceptions import PermissionDenied
from rest_framework.pagination import CursorPagination, PageNumberPagination
from rest_framework.parsers import FormParser, MultiPartParser
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.authentication.permissions import IsAccountActive
from apps.notifications.realtime import mark_inbox_read

from .history import mark_read, visible_messages
from .models import (
    Attachment,
    Conversation,
    ConversationClear,
    Message,
    MessageReaction,
    MessageStatus,
    MessageType,
)
from .permissions import conversation_is_blocked, ensure_can_message, ensure_conversation_participant
from .realtime import (
    broadcast_message_deleted,
    broadcast_message_edited,
    broadcast_message_reaction,
    broadcast_new_message,
    broadcast_status_update,
)
from .serializers import (
    CompactConversationSerializer,
    ConversationSerializer,
    EditMessageSerializer,
    ForwardMessageSerializer,
    MessageSerializer,
    ReactSerializer,
    SendMessageSerializer,
)
from .throttling import MessageSearchThrottle, MessageSendThrottle
from .utils import AttachmentValidationError, build_thumbnail, validate_attachment

User = get_user_model()


def direct_send_replay(conversation, request, client_id):
    if client_id is None:
        return None
    # Serialize concurrent submissions of the same attempt before writing media or notifications.
    Conversation.objects.select_for_update().get(pk=conversation.pk)
    message = conversation.messages.filter(sender=request.user, client_id=client_id).first()
    if message is None:
        return None
    if (
        message.is_deleted
        or not visible_messages(conversation.messages.all(), request.user.id).filter(pk=message.pk).exists()
    ):
        return Response({"detail": "The original message is no longer available."}, status=409)
    return Response(MessageSerializer(message, context={"request": request}).data)


class MessageCursorPagination(CursorPagination):
    """Reverse-chronological cursor pagination (newest first when
    paging "load older messages") - cursor-based rather than offset
    since conversations are append-mostly and offset pagination would
    shift under concurrent sends."""

    page_size = 30
    ordering = "-created_at"
    max_page_size = 100


class ConversationListView(APIView):
    """GET /messaging/conversations/ - the authenticated user's
    conversations, newest activity first.
    POST /messaging/conversations/ - opens (or returns existing) a 1:1
    conversation with {"user_id": "..."}.
    """

    permission_classes = [IsAuthenticated, IsAccountActive]

    def get(self, request):
        user_id = request.user.id
        cleared = ConversationClear.objects.filter(conversation_id=OuterRef("pk"), user_id=user_id)
        latest = visible_messages(Message.objects.filter(conversation_id=OuterRef("pk")), user_id).order_by(
            "-created_at", "-id"
        )
        conversations = (
            Conversation.objects.filter(Q(user_a=request.user) | Q(user_b=request.user))
            .select_related("user_a__profile", "user_b__profile")
            .annotate(
                cleared_for_viewer=Exists(cleared),
                visible_message_at=Subquery(latest.values("created_at")[:1]),
            )
            .filter(Q(cleared_for_viewer=False) | Q(visible_message_at__isnull=False))
            .order_by(F("visible_message_at").desc(nulls_last=True), "-created_at", "id")
        )
        if request.query_params.get("compact") == "true":
            unread = (
                MessageStatus.objects.filter(
                    message__in=visible_messages(Message.objects.filter(is_deleted=False), user_id),
                    message__conversation=OuterRef("pk"),
                    recipient_id=user_id,
                    read_at__isnull=True,
                )
                .values("message__conversation")
                .annotate(total=Count("pk"))
                .values("total")
            )
            compact = conversations.annotate(
                visible_message_type=Subquery(latest.values("message_type")[:1]),
                visible_message_deleted=Subquery(latest.values("is_deleted")[:1]),
                visible_message_preview=Subquery(
                    latest.annotate(preview=Substr("body", 1, 160)).values("preview")[:1]
                ),
                visible_unread=Coalesce(Subquery(unread), 0),
            )
            pagination = PageNumberPagination()
            pagination.page_size = 30
            page = pagination.paginate_queryset(compact, request, view=self)
            data = CompactConversationSerializer(page, many=True, context={"request": request}).data
            return pagination.get_paginated_response(data)
        serializer = ConversationSerializer(conversations, many=True, context={"request": request})
        return Response(serializer.data)

    @transaction.atomic
    def post(self, request):
        recipient_id = request.data.get("user_id")
        if not recipient_id:
            return Response({"detail": "user_id is required."}, status=status.HTTP_400_BAD_REQUEST)
        ensure_can_message(request.user.id, recipient_id)
        conversation = Conversation.get_or_create_direct(request.user.id, recipient_id)
        serializer = ConversationSerializer(conversation, context={"request": request})
        return Response(serializer.data, status=status.HTTP_201_CREATED)


class ConversationDetailView(APIView):
    permission_classes = [IsAuthenticated, IsAccountActive]

    def get(self, request, conversation_id):
        conversation = get_object_or_404(Conversation, id=conversation_id)
        ensure_conversation_participant(conversation, request.user.id)
        serializer = ConversationSerializer(conversation, context={"request": request})
        return Response(serializer.data)

    @transaction.atomic
    def delete(self, request, conversation_id):
        conversation = get_object_or_404(Conversation.objects.select_for_update(), id=conversation_id)
        ensure_conversation_participant(conversation, request.user.id)
        cleared_at = timezone.now()
        ConversationClear.objects.update_or_create(
            conversation=conversation, user=request.user, defaults={"cleared_at": cleared_at}
        )
        ids = conversation.messages.filter(created_at__lte=cleared_at).values("pk")
        mark_inbox_read(request.user.pk, target_type="message", target_id__in=ids)
        return Response(status=status.HTTP_204_NO_CONTENT)


class MessageListView(APIView):
    """GET /messaging/conversations/{id}/messages/ - paginated message
    history (oldest-to-newest within a page; use `cursor` param to page
    further back).
    POST /messaging/conversations/{id}/messages/ - send a text (or
    caption-only) message; use MessageAttachmentUploadView for media.
    """

    permission_classes = [IsAuthenticated, IsAccountActive]
    throttle_classes = [MessageSendThrottle]

    def get(self, request, conversation_id):
        conversation = get_object_or_404(Conversation, id=conversation_id)
        ensure_conversation_participant(conversation, request.user.id)

        messages = (
            visible_messages(conversation.messages.all(), request.user.id)
            .select_related("sender__profile", "attachment", "reply_to")
            .prefetch_related("reactions", "statuses")
            .order_by("-created_at")
        )
        if "focus" in request.query_params:
            from .history import focused_messages

            if conversation_is_blocked(conversation):
                raise PermissionDenied()
            page = focused_messages(messages, request.query_params["focus"])
            data = MessageSerializer(page, many=True, context={"request": request}).data
            return Response({"results": data, "next": None})
        paginator = MessageCursorPagination()
        page = paginator.paginate_queryset(messages, request, view=self)
        serializer = MessageSerializer(page, many=True, context={"request": request})
        return paginator.get_paginated_response(list(reversed(serializer.data)))

    @transaction.atomic
    def post(self, request, conversation_id):
        conversation = get_object_or_404(Conversation, id=conversation_id)
        ensure_conversation_participant(conversation, request.user.id)
        other_id = conversation.other_user_id(request.user.id)
        ensure_can_message(request.user.id, other_id)

        serializer = SendMessageSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        replay = direct_send_replay(conversation, request, data.get("client_id"))
        if replay is not None:
            return replay

        reply_to = None
        if data.get("reply_to"):
            reply_to = get_object_or_404(
                visible_messages(conversation.messages.all(), request.user.id), id=data["reply_to"]
            )

        message = Message.objects.create(
            conversation=conversation,
            sender=request.user,
            message_type=data.get("message_type", MessageType.TEXT),
            body=data.get("body", ""),
            reply_to=reply_to,
            client_id=data.get("client_id"),
        )
        MessageStatus.objects.create(message=message, recipient_id=other_id)
        conversation.last_message_at = message.created_at
        conversation.save(update_fields=["last_message_at"])

        payload = MessageSerializer(message, context={"request": request}).data
        broadcast_new_message(conversation, payload, exclude_user_id=None)
        return Response(payload, status=status.HTTP_201_CREATED)


class MessageAttachmentUploadView(APIView):
    """POST /messaging/conversations/{id}/messages/attachment/ -
    multipart upload for image/video/document/voice-note messages.
    Fields: message_type, file, body (optional caption), reply_to
    (optional), plus duration_seconds/width/height (optional client
    hints - width/height/duration for images are always recomputed
    server-side from the actual file when possible; for audio/video the
    client-reported duration is trusted since decoding server-side
    would require extra media libraries beyond Pillow).
    """

    permission_classes = [IsAuthenticated, IsAccountActive]
    parser_classes = [MultiPartParser, FormParser]
    throttle_classes = [MessageSendThrottle]

    @transaction.atomic
    def post(self, request, conversation_id):
        conversation = get_object_or_404(Conversation, id=conversation_id)
        ensure_conversation_participant(conversation, request.user.id)
        other_id = conversation.other_user_id(request.user.id)
        ensure_can_message(request.user.id, other_id)

        message_type = request.data.get("message_type")
        uploaded_file = request.FILES.get("file")
        if message_type not in {
            MessageType.IMAGE,
            MessageType.VIDEO,
            MessageType.DOCUMENT,
            MessageType.VOICE_NOTE,
        }:
            return Response({"detail": "message_type must be image/video/document/voice_note."}, status=400)
        if not uploaded_file:
            return Response({"detail": "file is required."}, status=status.HTTP_400_BAD_REQUEST)

        try:
            validate_attachment(message_type, uploaded_file.content_type, uploaded_file.size)
        except AttachmentValidationError as exc:
            return Response({"detail": str(exc)}, status=status.HTTP_400_BAD_REQUEST)

        from rest_framework import serializers as drf_serializers

        duration = drf_serializers.IntegerField(min_value=0, max_value=86400, allow_null=True).run_validation(
            request.data.get("duration_seconds") or None
        )
        caption = drf_serializers.CharField(max_length=4000, allow_blank=True).run_validation(
            request.data.get("body", "")
        )
        client_id = drf_serializers.UUIDField(allow_null=True).run_validation(request.data.get("client_id"))
        replay = direct_send_replay(conversation, request, client_id)
        if replay is not None:
            return replay
        if message_type == MessageType.IMAGE:
            try:
                from apps.core.media_validation import clean_photo

                uploaded_file = clean_photo(uploaded_file)
            except Exception:
                return Response({"detail": "Invalid image."}, status=400)
        if message_type == MessageType.VOICE_NOTE and uploaded_file.content_type == "audio/wav":
            from apps.core.media_validation import validate_recorded_wave

            try:
                duration = validate_recorded_wave(uploaded_file)
            except ValueError as exc:
                return Response({"detail": str(exc)}, status=400)
        reply_to = None
        reply_to_id = request.data.get("reply_to")
        if reply_to_id:
            reply_to = get_object_or_404(Message, id=reply_to_id, conversation=conversation)

        message = Message.objects.create(
            conversation=conversation,
            sender=request.user,
            message_type=message_type,
            body=caption,
            reply_to=reply_to,
            client_id=client_id,
        )

        thumbnail = None
        width = height = None
        if message_type == MessageType.IMAGE:
            thumbnail = build_thumbnail(uploaded_file)
            try:
                from PIL import Image

                uploaded_file.seek(0)
                with Image.open(uploaded_file) as img:
                    width, height = img.size
                uploaded_file.seek(0)
            except Exception:
                pass

        attachment = Attachment.objects.create(
            message=message,
            file=uploaded_file,
            content_type=uploaded_file.content_type,
            file_size=uploaded_file.size,
            file_name=getattr(uploaded_file, "name", ""),
            width=width,
            height=height,
            duration_seconds=duration,
        )
        if thumbnail:
            attachment.thumbnail.save(thumbnail.name, thumbnail, save=True)

        MessageStatus.objects.create(message=message, recipient_id=other_id)
        conversation.last_message_at = message.created_at
        conversation.save(update_fields=["last_message_at"])

        payload = MessageSerializer(message, context={"request": request}).data
        broadcast_new_message(conversation, payload, exclude_user_id=None)
        return Response(payload, status=status.HTTP_201_CREATED)


class MessageDetailView(APIView):
    """PATCH /messaging/messages/{id}/ - edit (sender-only, text
    messages only). DELETE /messaging/messages/{id}/ - delete;
    ?for_me=true deletes only for the requester, otherwise deletes for
    everyone (sender-only for "everyone" deletes)."""

    permission_classes = [IsAuthenticated, IsAccountActive]

    def patch(self, request, message_id):
        message = get_object_or_404(Message, id=message_id)
        ensure_conversation_participant(message.conversation, request.user.id)
        get_object_or_404(visible_messages(Message.objects.all(), request.user.id), pk=message.pk)
        if str(message.sender_id) != str(request.user.id):
            return Response(
                {"detail": "You can only edit your own messages."}, status=status.HTTP_403_FORBIDDEN
            )
        if message.is_deleted:
            return Response({"detail": "Cannot edit a deleted message."}, status=status.HTTP_400_BAD_REQUEST)
        if message.message_type != MessageType.TEXT:
            return Response(
                {"detail": "Only text messages can be edited."}, status=status.HTTP_400_BAD_REQUEST
            )

        serializer = EditMessageSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        message.body = serializer.validated_data["body"]
        message.edited_at = timezone.now()
        message.save(update_fields=["body", "edited_at"])

        payload = MessageSerializer(message, context={"request": request}).data
        broadcast_message_edited(message.conversation, payload)
        return Response(payload)

    def delete(self, request, message_id):
        message = get_object_or_404(Message, id=message_id)
        ensure_conversation_participant(message.conversation, request.user.id)
        get_object_or_404(visible_messages(Message.objects.all(), request.user.id), pk=message.pk)

        for_me_only = str(request.query_params.get("for_me", "")).lower() == "true"
        if for_me_only:
            from .models import DeletedForUser

            DeletedForUser.objects.get_or_create(message=message, user=request.user)
            mark_inbox_read(request.user.pk, target_type="message", target_id=message.pk)
            return Response(status=status.HTTP_204_NO_CONTENT)

        if str(message.sender_id) != str(request.user.id):
            return Response(
                {"detail": "You can only delete your own messages for everyone."},
                status=status.HTTP_403_FORBIDDEN,
            )
        message.soft_delete()
        mark_inbox_read(
            message.conversation.other_user_id(message.sender_id), target_type="message", target_id=message.pk
        )
        broadcast_message_deleted(message.conversation, str(message.id))
        return Response(status=status.HTTP_204_NO_CONTENT)


class MessageReplyView(APIView):
    """POST /messaging/messages/{id}/reply/ - convenience endpoint that
    creates a new message with reply_to set to {id}, in the same
    conversation as the original."""

    permission_classes = [IsAuthenticated, IsAccountActive]
    throttle_classes = [MessageSendThrottle]

    @transaction.atomic
    def post(self, request, message_id):
        original = get_object_or_404(Message, id=message_id)
        conversation = original.conversation
        ensure_conversation_participant(conversation, request.user.id)
        get_object_or_404(visible_messages(Message.objects.all(), request.user.id), pk=original.pk)
        other_id = conversation.other_user_id(request.user.id)
        ensure_can_message(request.user.id, other_id)

        serializer = SendMessageSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data

        message = Message.objects.create(
            conversation=conversation,
            sender=request.user,
            message_type=data.get("message_type", MessageType.TEXT),
            body=data.get("body", ""),
            reply_to=original,
        )
        MessageStatus.objects.create(message=message, recipient_id=other_id)
        conversation.last_message_at = message.created_at
        conversation.save(update_fields=["last_message_at"])

        payload = MessageSerializer(message, context={"request": request}).data
        broadcast_new_message(conversation, payload, exclude_user_id=None)
        return Response(payload, status=status.HTTP_201_CREATED)


class MessageForwardView(APIView):
    """POST /messaging/messages/{id}/forward/ - forwards a message to
    one or more recipients (by user_id); opens each 1:1 conversation as
    needed."""

    permission_classes = [IsAuthenticated, IsAccountActive]
    throttle_classes = [MessageSendThrottle]

    @transaction.atomic
    def post(self, request, message_id):
        original = get_object_or_404(Message, id=message_id)
        ensure_conversation_participant(original.conversation, request.user.id)
        get_object_or_404(visible_messages(Message.objects.all(), request.user.id), pk=original.pk)
        if original.is_deleted:
            return Response(
                {"detail": "Cannot forward a deleted message."}, status=status.HTTP_400_BAD_REQUEST
            )

        serializer = ForwardMessageSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        recipient_ids = serializer.validated_data["recipient_user_ids"]

        created = []
        errors = []
        for recipient_id in recipient_ids:
            try:
                ensure_can_message(request.user.id, recipient_id)
            except Exception as exc:  # PermissionDenied etc.
                errors.append({"user_id": str(recipient_id), "detail": str(exc)})
                continue

            conversation = Conversation.get_or_create_direct(request.user.id, recipient_id)
            new_message = Message.objects.create(
                conversation=conversation,
                sender=request.user,
                message_type=original.message_type,
                body=original.body,
                forwarded_from=original,
            )
            if hasattr(original, "attachment"):
                original_attachment = original.attachment
                Attachment.objects.create(
                    message=new_message,
                    file=original_attachment.file,
                    thumbnail=original_attachment.thumbnail or None,
                    content_type=original_attachment.content_type,
                    file_size=original_attachment.file_size,
                    file_name=original_attachment.file_name,
                    width=original_attachment.width,
                    height=original_attachment.height,
                    duration_seconds=original_attachment.duration_seconds,
                )
            MessageStatus.objects.create(message=new_message, recipient_id=recipient_id)
            conversation.last_message_at = new_message.created_at
            conversation.save(update_fields=["last_message_at"])

            payload = MessageSerializer(new_message, context={"request": request}).data
            broadcast_new_message(conversation, payload, exclude_user_id=None)
            created.append(payload)

        return Response({"forwarded": created, "errors": errors}, status=status.HTTP_201_CREATED)


class ReactionView(APIView):
    """POST /messaging/messages/{id}/reactions/ - add/replace my
    reaction. DELETE /messaging/messages/{id}/reactions/ - remove my
    reaction."""

    permission_classes = [IsAuthenticated, IsAccountActive]

    @transaction.atomic
    def post(self, request, message_id):
        message = get_object_or_404(Message, id=message_id)
        ensure_conversation_participant(message.conversation, request.user.id)
        get_object_or_404(visible_messages(Message.objects.all(), request.user.id), pk=message.pk)
        if message.is_deleted:
            return Response(
                {"detail": "Cannot react to a deleted message."}, status=status.HTTP_400_BAD_REQUEST
            )

        serializer = ReactSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        emoji = serializer.validated_data["emoji"]

        MessageReaction.objects.update_or_create(
            message=message, user=request.user, defaults={"emoji": emoji}
        )
        payload = MessageSerializer(message, context={"request": request}).data
        broadcast_message_reaction(message.conversation, payload)
        return Response(payload, status=status.HTTP_200_OK)

    def delete(self, request, message_id):
        message = get_object_or_404(Message, id=message_id)
        ensure_conversation_participant(message.conversation, request.user.id)
        get_object_or_404(visible_messages(Message.objects.all(), request.user.id), pk=message.pk)
        MessageReaction.objects.filter(message=message, user=request.user).delete()
        payload = MessageSerializer(message, context={"request": request}).data
        broadcast_message_reaction(message.conversation, payload)
        return Response(payload, status=status.HTTP_200_OK)


class MarkReadView(APIView):
    """POST /messaging/conversations/{id}/read/ - marks all unread
    messages sent *to* the requester in this conversation as read (and
    delivered, if not already). Real-time read-receipt push to the
    sender happens via the WebSocket broadcast below."""

    permission_classes = [IsAuthenticated, IsAccountActive]

    @transaction.atomic
    def post(self, request, conversation_id):
        conversation = get_object_or_404(Conversation, id=conversation_id)
        ensure_conversation_participant(conversation, request.user.id)

        message_ids = None
        if "message_ids" in request.data:
            message_ids = validation.ListField(child=validation.UUIDField(), max_length=100).run_validation(
                request.data["message_ids"]
            )
        updated = mark_read(conversation, request.user.id, message_ids)
        for offset in range(0, len(updated), 100):
            broadcast_status_update(
                conversation, updated[offset : offset + 100], "read", reader_id=str(request.user.id)
            )
        return Response({"marked_read": updated})


class MessageSearchView(APIView):
    """GET /messaging/search/?q=... - full-text-ish search (icontains)
    over the authenticated user's own message history, optionally
    scoped to a single conversation via ?conversation_id=."""

    permission_classes = [IsAuthenticated, IsAccountActive]
    throttle_classes = [MessageSearchThrottle]
    MAX_RESULTS = 30

    def get(self, request):
        query = request.query_params.get("q", "").strip()
        if len(query) < 2:
            return Response(
                {"detail": "Query must be at least 2 characters."}, status=status.HTTP_400_BAD_REQUEST
            )

        messages = (
            visible_messages(
                Message.objects.filter(
                    Q(conversation__user_a=request.user) | Q(conversation__user_b=request.user),
                    body__icontains=query,
                    is_deleted=False,
                ),
                request.user.id,
            )
            .select_related("sender__profile", "conversation")
            .order_by("-created_at")
        )

        conversation_id = request.query_params.get("conversation_id")
        if conversation_id:
            messages = messages.filter(conversation_id=conversation_id)

        messages = messages[: self.MAX_RESULTS]
        serializer = MessageSerializer(messages, many=True, context={"request": request})
        return Response(serializer.data)
