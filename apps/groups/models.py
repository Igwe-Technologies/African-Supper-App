from django.conf import settings
from django.db import models

from apps.core.models import BaseModel


class Group(BaseModel):
    owner = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    name = models.CharField(max_length=100)
    avatar = models.ImageField(upload_to="group-avatars/", blank=True)
    invite_token = models.UUIDField(unique=True, null=True, editable=False)
    invite_expires_at = models.DateTimeField(null=True, editable=False)


class Membership(BaseModel):
    group = models.ForeignKey(Group, on_delete=models.CASCADE, related_name="memberships")
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    accepted = models.BooleanField(default=False)
    is_admin = models.BooleanField(default=False)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["group", "user"], name="unique_group_member")]


class GroupMessage(BaseModel):
    group = models.ForeignKey(Group, on_delete=models.CASCADE, related_name="messages")
    author = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    body = models.CharField(max_length=4000, blank=True)
    voice_file = models.FileField(upload_to="group-voice/", blank=True)
    duration_seconds = models.PositiveSmallIntegerField(null=True)
    client_id = models.UUIDField(null=True, editable=False)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["group", "author", "client_id"], name="unique_group_message_client_id"
            ),
        ]
