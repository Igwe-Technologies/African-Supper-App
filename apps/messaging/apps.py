from django.apps import AppConfig


class MessagingConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "apps.messaging"

    def ready(self):
        from django.db.models.signals import post_save

        from .models import Message

        post_save.connect(
            notify_recipient, sender=Message, dispatch_uid="sankofa_direct_message_notification"
        )


def notify_recipient(sender, instance, created, raw=False, **kwargs):
    if created and not raw:
        from apps.notifications.models import Notification

        Notification.objects.create(
            user_id=instance.conversation.other_user_id(instance.sender_id),
            kind="chat",
            target_type="message",
            target_id=instance.pk,
            text="You have a new chat message.",
        )
