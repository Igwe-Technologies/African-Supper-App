from django.core.management.base import BaseCommand
from django.db import transaction
from django.utils import timezone

from apps.notifications.models import Notification, Reminder


class Command(BaseCommand):
    help = "Deliver due reminders to the private in-app inbox. Run every minute."

    def handle(self, *args, **options):
        count = 0
        with transaction.atomic():
            for r in (
                Reminder.objects.select_for_update()
                .filter(delivered_at__isnull=True, due_at__lte=timezone.now(), user__is_active=True)
                .order_by("due_at")[:500]
            ):
                Notification.objects.create(user=r.user, kind="reminder", text=r.title)
                r.delivered_at = timezone.now()
                r.save(update_fields=["delivered_at"])
                count += 1
        self.stdout.write(f"Delivered {count} reminders")
