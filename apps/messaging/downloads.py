from pathlib import PurePosixPath

from django.http import FileResponse
from django.shortcuts import get_object_or_404
from rest_framework.exceptions import NotFound
from rest_framework.views import APIView

from .history import visible_messages
from .models import Attachment, Message
from .permissions import conversation_is_blocked, ensure_conversation_participant


class AttachmentDownloadView(APIView):
    def get(self, request, attachment_id):
        attachment = get_object_or_404(
            Attachment.objects.select_related("message__conversation"), id=attachment_id
        )
        message = attachment.message
        ensure_conversation_participant(message.conversation, request.user.id)
        if (
            conversation_is_blocked(message.conversation)
            or message.is_deleted
            or not visible_messages(Message.objects.filter(pk=message.pk), request.user.id).exists()
        ):
            raise NotFound()
        thumbnail = request.query_params.get("thumbnail") == "true"
        file = attachment.thumbnail if thumbnail else attachment.file
        if not file:
            raise NotFound()
        try:
            response = FileResponse(
                file.open("rb"),
                as_attachment=True,
                filename=f"attachment{PurePosixPath(file.name).suffix}",
                content_type=(
                    "image/jpeg" if thumbnail else attachment.content_type or "application/octet-stream"
                ),
            )
        except FileNotFoundError:
            raise NotFound()
        response["Cache-Control"] = "private, no-store"
        response["X-Content-Type-Options"] = "nosniff"
        return response
