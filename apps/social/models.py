from django.conf import settings
from django.db import models

from apps.core.models import BaseModel


class Post(BaseModel):
    author = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    body = models.TextField(max_length=4000, blank=True)
    audience = models.CharField(
        max_length=10,
        choices=[
            ("private", "Only me"),
            ("contacts", "Contacts"),
            ("followers", "Followers"),
            ("public", "Public"),
        ],
        default="private",
    )
    allow_video_downloads = models.BooleanField(default=False)
    allow_photo_downloads = models.BooleanField(default=False)
    allow_card_exports = models.BooleanField(default=False)
    is_hidden = models.BooleanField(default=False)
    publish_key = models.UUIDField(null=True, editable=False)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["author", "publish_key"], name="unique_post_publish_key")
        ]


class Comment(BaseModel):
    post = models.ForeignKey(Post, on_delete=models.CASCADE, related_name="comments")
    author = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    body = models.CharField(max_length=1000)
    is_hidden = models.BooleanField(default=False)


class Like(BaseModel):
    post = models.ForeignKey(Post, on_delete=models.CASCADE, related_name="likes")
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["post", "user"], name="unique_post_like")]


class Follow(BaseModel):
    follower = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="+")
    author = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="social_followers"
    )

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["follower", "author"], name="unique_social_follow"),
            models.CheckConstraint(condition=~models.Q(follower=models.F("author")), name="no_self_follow"),
        ]


class Repost(BaseModel):
    post = models.ForeignKey(Post, on_delete=models.CASCADE, related_name="reposts")
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["post", "user"], name="unique_social_repost")]


class ContentMedia(BaseModel):
    owner = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    post = models.ForeignKey(Post, on_delete=models.CASCADE, null=True, related_name="media")
    story = models.ForeignKey("stories.Story", on_delete=models.CASCADE, null=True, related_name="media")
    file = models.FileField(upload_to="community/")
    cover = models.FileField(upload_to="community/", blank=True)
    kind = models.CharField(max_length=5, choices=[("photo", "Photo"), ("video", "Video")])
    duration_seconds = models.PositiveSmallIntegerField(default=0)
    position = models.PositiveSmallIntegerField(default=0)
    upload_key = models.UUIDField(null=True, editable=False)
    upload_fingerprint = models.CharField(max_length=64, blank=True, editable=False)

    class Meta:
        ordering = ["position", "id"]
        constraints = [
            models.UniqueConstraint(fields=["owner", "upload_key"], name="unique_community_upload_key"),
            models.CheckConstraint(
                condition=models.Q(post__isnull=True) | models.Q(story__isnull=True),
                name="media_has_at_most_one_parent",
            ),
        ]


class PostActivity(BaseModel):
    post = models.ForeignKey(Post, on_delete=models.CASCADE, related_name="activity")
    viewer_key = models.CharField(max_length=64)
    day = models.DateField()
    viewed = models.BooleanField(default=False)
    shared = models.BooleanField(default=False)
    watch_seconds = models.PositiveSmallIntegerField(default=0)
    completed = models.BooleanField(default=False)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["post", "viewer_key", "day"], name="unique_daily_post_activity")
        ]


class CommunityActivity(BaseModel):
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="+")
    day = models.DateField()

    class Meta:
        constraints = [models.UniqueConstraint(fields=["user", "day"], name="unique_community_activity_day")]
        indexes = [models.Index(fields=["day"])]


class Bookmark(BaseModel):
    """A private save relationship. Reading the post still requires visibility."""

    post = models.ForeignKey(Post, on_delete=models.CASCADE, related_name="bookmarks")
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["user", "post"], name="unique_echo_bookmark")]
