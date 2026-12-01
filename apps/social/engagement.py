"""Small first-party counters with daily deduplication and no tracking SDK."""

from datetime import timedelta

from django.db import transaction
from django.db.models import Count, Sum
from django.utils import timezone
from django.utils.crypto import salted_hmac

from apps.social.models import CommunityActivity, PostActivity


def record_active(user):
    CommunityActivity.objects.get_or_create(user=user, day=timezone.localdate())


@transaction.atomic
def record_engagement(post, user, event, watch_seconds=0):
    record_active(user)
    if post.author_id == user.id:
        return
    key = salted_hmac("sankofa.community.viewer", f"{post.id}:{user.id}", algorithm="sha256").hexdigest()
    row, _ = PostActivity.objects.select_for_update().get_or_create(
        post=post, viewer_key=key, day=timezone.localdate()
    )
    if event == "share":
        if not row.shared:
            row.shared = True
            row.save(update_fields=["shared"])
        return
    duration = post.media.filter(kind="video").values_list("duration_seconds", flat=True).first() or 0
    row.viewed = True
    row.watch_seconds = min(duration, max(row.watch_seconds, watch_seconds))
    row.completed = duration > 0 and row.watch_seconds / duration >= 0.95
    row.save(update_fields=["viewed", "watch_seconds", "completed"])


def post_metrics(post):
    rows = post.activity.filter(day__gte=timezone.localdate() - timedelta(days=29))
    views = rows.filter(viewed=True)
    video_plays = views.filter(watch_seconds__gt=0).count()
    complete = views.filter(completed=True).count()
    return {
        "views": views.count(),
        "unique_viewers": views.aggregate(n=Count("viewer_key", distinct=True))["n"],
        "watch_seconds": views.aggregate(n=Sum("watch_seconds"))["n"] or 0,
        "video_plays": video_plays,
        "completion_rate": round(complete * 100 / video_plays, 1) if video_plays else 0,
        "shares": rows.filter(shared=True).count(),
        "likes": post.likes.count(),
        "comments": post.comments.filter(is_hidden=False).count(),
        "reposts": post.reposts.count(),
    }
