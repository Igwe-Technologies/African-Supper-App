from django.conf import settings
from django.db import models

from apps.core.models import BaseModel


class Notification(BaseModel):
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    kind = models.CharField(max_length=32)
    text = models.CharField(max_length=300)
    read_at = models.DateTimeField(null=True, blank=True)


class Reminder(BaseModel):
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    title = models.CharField(max_length=200)
    due_at = models.DateTimeField()
    delivered_at = models.DateTimeField(null=True, blank=True)

    target_type = models.CharField(
        max_length=20,
        blank=True,
        choices=[
            ("", "None"),
            ("chat", "Chat"),
            ("message", "Message"),
            ("group", "Group"),
            ("group_message", "Group message"),
            ("listing", "Listing"),
        ],
    )
    target_id = models.UUIDField(null=True, blank=True)
    completed_at = models.DateTimeField(null=True, blank=True)


class PushDelivery(BaseModel):
    reminder = models.ForeignKey(Reminder, on_delete=models.CASCADE)
    device = models.ForeignKey("authentication.Device", on_delete=models.CASCADE)
    scheduled_for = models.DateTimeField()
    sent_at = models.DateTimeField(null=True, blank=True)
    attempts = models.PositiveSmallIntegerField(default=0)
    next_attempt_at = models.DateTimeField()

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["reminder", "device", "scheduled_for"], name="unique_reminder_push"
            )
        ]
