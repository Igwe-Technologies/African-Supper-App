from django.conf import settings
from django.db import models

from apps.core.models import BaseModel


class Report(BaseModel):
    reporter = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True)
    target_type = models.CharField(
        max_length=16, choices=[("post", "Post"), ("listing", "Listing"), ("user", "User")]
    )
    target_id = models.UUIDField()
    reason = models.CharField(max_length=1000)
    status = models.CharField(
        max_length=16,
        choices=[("open", "Open"), ("reviewing", "Reviewing"), ("resolved", "Resolved")],
        default="open",
    )
