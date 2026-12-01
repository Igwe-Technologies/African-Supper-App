from django.conf import settings
from django.db import models

from apps.core.models import BaseModel


class AuditEvent(BaseModel):
    actor = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True)
    action = models.CharField(max_length=64)
    target_id = models.UUIDField(null=True)

    class Meta:
        permissions = [("view_community_analytics", "Can view community analytics")]
