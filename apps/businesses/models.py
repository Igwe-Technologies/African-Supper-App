from django.conf import settings
from django.db import models

from apps.core.models import BaseModel


class Business(BaseModel):
    owner = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    name = models.CharField(max_length=100)
    description = models.TextField(max_length=2000, blank=True)
    is_published = models.BooleanField(default=False)
    is_verified = models.BooleanField(default=False)
