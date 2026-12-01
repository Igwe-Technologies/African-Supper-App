from django.apps import AppConfig


class NotificationsConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "apps.notifications"

    def ready(self):
        from django.db.models.signals import post_save

        from .models import Notification

        post_save.connect(notify_inbox, sender=Notification, dispatch_uid="sankofa_inbox_changed")


def notify_inbox(sender, instance, raw=False, **kwargs):
    if not raw:
        from .realtime import invalidate_inbox

        invalidate_inbox(instance.user_id)
