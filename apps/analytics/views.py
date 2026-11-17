from datetime import timedelta

from django.contrib.auth import get_user_model
from django.db.models import Count
from django.db.models.functions import TruncDate
from django.utils import timezone
from rest_framework.exceptions import PermissionDenied
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.marketplace.models import Listing
from apps.moderation.models import Report
from apps.social.models import CommunityActivity, Post
from apps.stories.models import Story


def overview(days=7):
    users = get_user_model().objects.all()
    today = timezone.localdate()
    start = today - timedelta(days=days - 1)
    open_reports = Report.objects.exclude(status="resolved")
    active = CommunityActivity.objects.filter(day__gte=start)

    def daily(qs):
        return {
            row["day"]: row["n"]
            for row in qs.annotate(day=TruncDate("created_at"))
            .values("day")
            .annotate(n=Count("pk"))
            .filter(day__gte=start)
        }

    series = [daily(qs) for qs in (users, Post.objects.all(), Story.objects.all(), Report.objects.all())]
    activity = {row["day"]: row["n"] for row in active.values("day").annotate(n=Count("pk"))}
    trends = []
    for offset in range(days):
        day = today - timedelta(days=offset)
        signups, posts, stories, reports = [counts.get(day, 0) for counts in series]
        trends.append(
            {
                "day": day,
                "signups": signups,
                "posts": posts,
                "stories": stories,
                "reports": reports,
                "active": activity.get(day, 0),
            }
        )
    return {
        "active_users": users.filter(is_active=True).count(),
        "engaged_users": active.values("user_id").distinct().count(),
        "signups": users.filter(created_at__date__gte=start).count(),
        "posts": Post.objects.count(),
        "stories": Story.objects.filter(expires_at__gt=timezone.now(), is_hidden=False).count(),
        "listings": Listing.objects.count(),
        "open_reports": open_reports.count(),
        "trends": trends,
    }


class OverviewView(APIView):
    def get(self, request):
        if not request.user.is_staff or not request.user.has_perm("administration.view_community_analytics"):
            raise PermissionDenied()
        return Response(overview())
