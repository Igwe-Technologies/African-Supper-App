from django.conf import settings
from django.db import models

from apps.core.models import BaseModel


class Call(BaseModel):
    caller = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="outgoing_calls"
    )
    recipient = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="incoming_calls"
    )
    kind = models.CharField(max_length=8, choices=[("audio", "Audio"), ("video", "Video")])
    status = models.CharField(
        max_length=12,
        choices=[
            ("ringing", "Ringing"),
            ("accepted", "Accepted"),
            ("declined", "Declined"),
            ("ended", "Ended"),
        ],
        default="ringing",
    )
    expires_at = models.DateTimeField()
