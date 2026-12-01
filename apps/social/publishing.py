from django.db import transaction
from django.utils import timezone
from rest_framework import serializers
from rest_framework.exceptions import ValidationError
from rest_framework.response import Response

from apps.contacts.models import Contact
from apps.core.access import blocked_ids
from apps.social.engagement import record_active
from apps.social.media import STAGING_AGE, media_data, staged


class PublishSerializer(serializers.ModelSerializer):
    media = serializers.SerializerMethodField()
    media_ids = serializers.ListField(
        child=serializers.UUIDField(), max_length=6, write_only=True, required=False
    )
    publish_key = serializers.UUIDField(write_only=True, required=False)

    def get_media(self, obj):
        return [
            media_data(
                item,
                downloads_allowed=(
                    obj.allow_video_downloads if item.kind == "video" else obj.allow_photo_downloads
                ),
            )
            for item in obj.media.all()
        ]

    def validate(self, data):
        if self.instance and ("media_ids" in data or "publish_key" in data):
            raise ValidationError("Media cannot be changed after publishing.")
        ids = data.get("media_ids", [])
        if len(ids) != len(set(ids)):
            raise ValidationError({"media_ids": "Each upload may only be used once."})
        body = data.get("body", getattr(self.instance, "body", "")).strip()
        if "body" in data:
            data["body"] = body
        if not body and not ids and not (self.instance and self.instance.media.exists()):
            raise ValidationError({"body": "Add a caption or media."})
        return data

    def attach_media(self, content, media_ids, story=False):
        user = self.context["request"].user
        drafts = {
            m.id: m
            for m in staged(user)
            .select_for_update()
            .filter(pk__in=media_ids, created_at__gte=timezone.now() - STAGING_AGE)
        }
        if len(drafts) != len(media_ids):
            raise ValidationError({"media_ids": "An upload is missing or has already been used."})
        if (story and len(drafts) > 1) or sum(m.kind == "video" for m in drafts.values()) > 1:
            raise ValidationError(
                {"media_ids": "Choose one status attachment, or up to six Echo attachments with one video."}
            )
        for position, ident in enumerate(media_ids):
            media = drafts[ident]
            field = "story" if story else "post"
            setattr(media, field, content)
            media.position = position
            media.save(update_fields=[field, "position"])


class PublishViewMixin:
    @transaction.atomic
    def create(self, request, *args, **kwargs):
        # A lost success response can be retried, even after staged media is attached.
        user = request.user
        type(user).objects.select_for_update().get(pk=user.pk)
        key = request.data.get("publish_key")
        if key:
            key = serializers.UUIDField().run_validation(key)
            model = self.get_serializer_class().Meta.model
            existing = model.objects.filter(**{self.owner_field: user}, publish_key=key).first()
            if existing:
                # Don't let an old retry expose media from expired or hidden content.
                existing = self.get_queryset().filter(pk=existing.pk).first()
                if not existing:
                    raise ValidationError("This draft was already published and is no longer available.")
                return Response(self.get_serializer(existing).data)
        result = super().create(request, *args, **kwargs)
        record_active(user)
        return result


def validate_selected_contacts(user, values):
    actual = (
        Contact.objects.filter(
            owner=user, is_blocked=False, contact_user__is_active=True, contact_user_id__in=values
        )
        .exclude(contact_user_id__in=blocked_ids(user))
        .values_list("contact_user_id", flat=True)
    )
    if set(values) != set(actual):
        raise ValidationError({"selected_ids": "Select people from your available contacts."})
