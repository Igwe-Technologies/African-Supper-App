from pathlib import PurePosixPath

from django.shortcuts import get_object_or_404
from rest_framework.exceptions import NotFound
from rest_framework.views import APIView

from apps.social.playback import private_media_response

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
        return private_media_response(
            request,
            file,
            "image/jpeg" if thumbnail else attachment.content_type or "application/octet-stream",
            f"attachment{PurePosixPath(file.name).suffix}",
            as_attachment=True,
        )
