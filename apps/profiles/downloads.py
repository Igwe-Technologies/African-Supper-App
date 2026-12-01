from django.http import FileResponse
from django.shortcuts import get_object_or_404
from rest_framework.exceptions import NotFound
from rest_framework.views import APIView

from .models import Profile
from .permissions import can_view_profile


class AvatarDownloadView(APIView):
    def get(self, request, user_id):
        profile = get_object_or_404(Profile, user_id=user_id)
        if not profile.avatar or not can_view_profile(request.user.id, profile):
            raise NotFound()
        try:
            response = FileResponse(
                profile.avatar.open("rb"),
                content_type="application/octet-stream",
                as_attachment=True,
                filename="avatar",
            )
        except FileNotFoundError:
            raise NotFound()
        response["Cache-Control"] = "private, no-store"
        response["X-Content-Type-Options"] = "nosniff"
        return response
