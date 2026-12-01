from datetime import timedelta

from django.core.management.base import BaseCommand
from django.utils import timezone

from apps.authentication.models import OTPCode
from apps.calls.models import Call
from apps.notifications.models import Notification
from apps.stories.models import Story


class Command(BaseCommand):
    help = "Remove expired OTPs, stories, old notifications and old ended call metadata."

    def handle(self, *args, **options):
        now = timezone.now()
        OTPCode.objects.filter(expires_at__lt=now - timedelta(days=1)).delete()
        Story.objects.filter(expires_at__lte=now).delete()
        Notification.objects.filter(created_at__lt=now - timedelta(days=90)).delete()
        Call.objects.filter(status="ringing", expires_at__lte=now).update(status="ended")
        Call.objects.filter(
            status__in=["ended", "declined"], created_at__lt=now - timedelta(days=30)
        ).delete()
        self.stdout.write("Retention cleanup complete")
