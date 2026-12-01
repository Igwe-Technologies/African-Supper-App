from django.conf import settings
from django.db import models

from apps.core.models import BaseModel


class Story(BaseModel):
    owner = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    body = models.CharField(max_length=1000, blank=True)
    audience = models.CharField(
        max_length=10,
        choices=[("private", "Only me"), ("contacts", "Contacts"), ("selected", "Selected contacts")],
        default="contacts",
    )
    expires_at = models.DateTimeField(db_index=True)
    allow_video_downloads = models.BooleanField(default=False)
    allow_photo_downloads = models.BooleanField(default=False)
    is_hidden = models.BooleanField(default=False)
    publish_key = models.UUIDField(null=True, editable=False)
    selected_contacts = models.ManyToManyField(settings.AUTH_USER_MODEL, related_name="+", blank=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["owner", "publish_key"], name="unique_story_publish_key")
        ]


class StoryView(BaseModel):
    story = models.ForeignKey(Story, on_delete=models.CASCADE, related_name="views")
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["story", "user"], name="unique_story_view")]


class StoryReaction(BaseModel):
    story = models.ForeignKey(Story, on_delete=models.CASCADE, related_name="reactions")
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["story", "user"], name="unique_story_reaction")]
