from django.contrib.auth import get_user_model
from rest_framework.exceptions import PermissionDenied
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.marketplace.models import Listing
from apps.moderation.models import Report
from apps.social.models import Post


class OverviewView(APIView):
    def get(self, request):
        if not request.user.is_superuser:
            raise PermissionDenied()
        # Aggregate operational counts only; no tracking SDK, location or browsing history.
        return Response(
            {
                "active_users": get_user_model().objects.filter(is_active=True).count(),
                "posts": Post.objects.count(),
                "listings": Listing.objects.count(),
                "open_reports": Report.objects.filter(status="open").count(),
            }
        )
