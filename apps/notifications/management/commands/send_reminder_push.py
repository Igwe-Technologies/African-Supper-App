from datetime import timedelta

from django.conf import settings
from django.core.management.base import BaseCommand
from django.db import transaction
from django.utils import timezone

from apps.core.branding import NAME
from apps.notifications.models import PushDelivery


def send(device, reminder):
    import firebase_admin
    from firebase_admin import messaging

    try:
        app = firebase_admin.get_app()
    except ValueError:
        app = firebase_admin.initialize_app(options={"httpTimeout": 10})
    # No message, reminder title, sender, location or account name goes to FCM.
    messaging.send(
        messaging.Message(
            token=device.push_token,
            notification=messaging.Notification(
                title=NAME, body="You have a reminder. Open the app to view it."
            ),
            android=messaging.AndroidConfig(
                ttl=timedelta(hours=1),
                collapse_key=str(reminder.id),
                notification=messaging.AndroidNotification(tag=str(reminder.id)),
            ),
        ),
        app=app,
    )


class Command(BaseCommand):
    help = "Send queued generic reminder alerts. Run every minute after deliver_reminders."

    def handle(self, *args, **options):
        if not settings.REMINDER_PUSH_ENABLED:
            self.stdout.write("Reminder push disabled")
            return
        ids = list(
            PushDelivery.objects.filter(
                sent_at__isnull=True, attempts__lt=5, next_attempt_at__lte=timezone.now()
            )
            .order_by("next_attempt_at")
            .values_list("id", flat=True)[:100]
        )
        for ident in ids:
            with transaction.atomic():
                item = (
                    PushDelivery.objects.select_for_update()
                    .select_related("device__user", "reminder")
                    .get(pk=ident)
                )
                if item.sent_at or item.next_attempt_at > timezone.now():
                    continue
                d, r = item.device, item.reminder
                if (
                    d.is_revoked
                    or not d.user.is_active
                    or not d.push_token
                    or r.completed_at
                    or r.due_at != item.scheduled_for
                    or r.due_at < timezone.now() - timedelta(days=1)
                ):
                    item.delete()
                    continue
                item.attempts += 1
                try:
                    send(d, r)
                except Exception:
                    # Do not log credentials, tokens, payloads, or provider exceptions.
                    item.next_attempt_at = timezone.now() + timedelta(minutes=2**item.attempts)
                else:
                    item.sent_at = timezone.now()
                item.save(update_fields=["attempts", "next_attempt_at", "sent_at"])
        self.stdout.write("Reminder push queue processed")
