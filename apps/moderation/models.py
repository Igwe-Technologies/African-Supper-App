from django.conf import settings
from django.db import models

from apps.core.models import BaseModel


class Report(BaseModel):
    reporter = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True)
    target_type = models.CharField(
        max_length=16,
        choices=[
            ("post", "Post"),
            ("listing", "Listing"),
            ("user", "User"),
            ("story", "Story"),
            ("comment", "Comment"),
            ("message", "Chat message"),
        ],
    )
    target_id = models.UUIDField()
    reason = models.CharField(max_length=1000)
    category = models.CharField(
        max_length=24,
        default="other",
        choices=[
            ("spam", "Spam"),
            ("harassment", "Harassment"),
            ("scam", "Scam or impersonation"),
            ("unsafe", "Unsafe content"),
            ("privacy", "Privacy violation"),
            ("other", "Other"),
        ],
    )
    evidence = models.JSONField(default=dict, blank=True)
    decision = models.CharField(max_length=16, blank=True)
    decision_reason = models.CharField(max_length=1000, blank=True)
    status = models.CharField(
        max_length=16,
        choices=[("open", "Open"), ("reviewing", "Reviewing"), ("resolved", "Resolved")],
        default="open",
    )

    class Meta:
        permissions = [
            ("take_down_reported_content", "Can take down content from a moderation report"),
            ("warn_reported_account", "Can warn an account from a moderation report"),
        ]
