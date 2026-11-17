from datetime import timedelta

from django.core.management.base import BaseCommand
from django.db import transaction
from django.utils import timezone

from apps.moderation.models import Report
from apps.social.models import CommunityActivity, ContentMedia, PostActivity
from apps.stories.models import Story


class Command(BaseCommand):
    help = "Remove abandoned uploads, old stories and aged community measurement and report evidence."

    def handle(self, *args, **options):
        now = timezone.now()
        with transaction.atomic():
            # Recheck the parent fields under a row lock so publishing can finish
            # safely if it overlaps this command.
            drafts = ContentMedia.objects.filter(
                post__isnull=True, story__isnull=True, created_at__lt=now - timedelta(days=1)
            )
            ids = list(drafts.select_for_update().order_by("created_at").values_list("id", flat=True)[:100])
            drafts.filter(id__in=ids).delete()
        expired = Story.objects.filter(expires_at__lt=now - timedelta(days=30))
        ids = list(expired.order_by("expires_at").values_list("id", flat=True)[:100])
        expired.filter(id__in=ids).delete()
        for model in (CommunityActivity, PostActivity):
            model.objects.filter(day__lt=timezone.localdate() - timedelta(days=30)).delete()
        Report.objects.filter(status="resolved", updated_at__lt=now - timedelta(days=90)).exclude(
            evidence={}
        ).update(evidence={})
        self.stdout.write("Community retention cleanup complete.")
