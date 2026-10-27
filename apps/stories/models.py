from django.conf import settings
from django.db import models

from apps.core.models import BaseModel


class Story(BaseModel):
    owner = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    body = models.CharField(max_length=1000)
    audience = models.CharField(
        max_length=10, choices=[("private", "Only me"), ("contacts", "Contacts")], default="private"
    )
    expires_at = models.DateTimeField()
