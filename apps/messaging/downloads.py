from django.http import FileResponse
from django.shortcuts import get_object_or_404
from rest_framework.exceptions import NotFound
from rest_framework.views import APIView

from .models import Attachment
from .permissions import ensure_conversation_participant


class AttachmentDownloadView(APIView):
    def get(self, request, attachment_id):
        attachment = get_object_or_404(
            Attachment.objects.select_related("message__conversation"), id=attachment_id
        )
        message = attachment.message
        ensure_conversation_participant(message.conversation, request.user.id)
        if message.is_deleted or message.deleted_for.filter(user=request.user).exists():
            raise NotFound()
        file = attachment.thumbnail if request.query_params.get("thumbnail") == "true" else attachment.file
        if not file:
            raise NotFound()
        try:
            response = FileResponse(file.open("rb"), as_attachment=True, filename="attachment")
        except FileNotFoundError:
            raise NotFound()
        response["Cache-Control"] = "private, no-store"
        response["X-Content-Type-Options"] = "nosniff"
        return response
