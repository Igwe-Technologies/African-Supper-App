"""DRF serializers for apps.profiles.

Response-shaping notes (see /docs/security.md, IDOR-avoidance note in
architecture.md):
- `PublicProfileSerializer` applies privacy-field masking in
  `to_representation` based on the requesting user, so a single
  serializer can't accidentally leak private profile/status/location
  data purely because of a missing view-level check - the masking is
  baked into the serialization step itself as a second line of defense.
"""

from django.contrib.auth import get_user_model
from rest_framework import serializers

from . import permissions as profile_permissions
from .models import BlockedUser, PrivacyLevel, Profile
from .utils import normalize_username

User = get_user_model()


class MyProfileSerializer(serializers.ModelSerializer):
    """Full, unmasked profile - only ever returned for the profile's own
    owner (GET/PATCH /profiles/me/).
    """

    phone_number = serializers.CharField(source="user.phone_number", read_only=True)
    email = serializers.CharField(source="user.email", read_only=True)
    avatar_url = serializers.SerializerMethodField()

    class Meta:
        model = Profile
        fields = [
            "id",
            "username",
            "display_name",
            "bio",
            "avatar_url",
            "country",
            "location_text",
            "is_online",
            "last_seen_at",
            "discoverable_by_phone",
            "allow_followers",
            "profile_visibility",
            "status_visibility",
            "message_permission",
            "call_permission",
            "phone_number",
            "email",
            "created_at",
        ]
        read_only_fields = ["id", "is_online", "last_seen_at", "created_at"]

    def get_avatar_url(self, obj):
        request = self.context.get("request")
        if not obj.avatar:
            return None
        url = f"/api/v1/profiles/{obj.user_id}/avatar/?v={int(obj.updated_at.timestamp() * 1000)}"
        return request.build_absolute_uri(url) if request else url


class MyProfileUpdateSerializer(serializers.ModelSerializer):
    """Editable profile fields; also supports saving both names together."""

    username = serializers.CharField(max_length=20, required=False)

    def validate_username(self, value):
        validator = UsernameUpdateSerializer(context={"current_profile_id": self.instance.id})
        return validator.validate_username(value)

    class Meta:
        model = Profile
        fields = [
            "username",
            "display_name",
            "bio",
            "country",
            "location_text",
            "discoverable_by_phone",
            "allow_followers",
            "profile_visibility",
            "status_visibility",
            "message_permission",
            "call_permission",
        ]

    def validate_bio(self, value):
        return value.strip()

    def validate_display_name(self, value):
        return value.strip()


class UsernameUpdateSerializer(serializers.Serializer):
    username = serializers.CharField(max_length=20)

    def validate_username(self, value):
        normalized = normalize_username(value)
        from .models import username_validator

        username_validator(normalized)
        qs = Profile.objects.filter(username=normalized)
        current_profile_id = self.context.get("current_profile_id")
        if current_profile_id:
            qs = qs.exclude(id=current_profile_id)
        if qs.exists():
            raise serializers.ValidationError("This username is already taken.")
        return normalized


class PublicProfileSerializer(serializers.ModelSerializer):
    """Privacy-aware view of another user's profile.

    Fields are masked (set to None / a fixed placeholder) rather than
    omitted, so the response shape is stable for API consumers
    regardless of the viewer's privacy access - only the *values* change.
    """

    user_id = serializers.UUIDField(source="user.id", read_only=True)
    avatar_url = serializers.SerializerMethodField()
    is_blocked_by_me = serializers.SerializerMethodField()
    can_message = serializers.SerializerMethodField()
    can_call = serializers.SerializerMethodField()

    class Meta:
        model = Profile
        fields = [
            "user_id",
            "username",
            "display_name",
            "bio",
            "avatar_url",
            "country",
            "location_text",
            "is_online",
            "last_seen_at",
            "is_blocked_by_me",
            "can_message",
            "can_call",
        ]

    def _viewer_id(self):
        request = self.context.get("request")
        return request.user.id if request and request.user.is_authenticated else None

    def get_avatar_url(self, obj):
        request = self.context.get("request")
        if not obj.avatar:
            return None
        url = f"/api/v1/profiles/{obj.user_id}/avatar/?v={int(obj.updated_at.timestamp() * 1000)}"
        return request.build_absolute_uri(url) if request else url

    def get_is_blocked_by_me(self, obj):
        viewer_id = self._viewer_id()
        if viewer_id is None:
            return False
        return BlockedUser.objects.filter(blocker_id=viewer_id, blocked_id=obj.user_id).exists()

    def get_can_message(self, obj):
        viewer_id = self._viewer_id()
        if viewer_id is None:
            return False
        return profile_permissions.can_message(viewer_id, obj)

    def get_can_call(self, obj):
        viewer_id = self._viewer_id()
        if viewer_id is None:
            return False
        return profile_permissions.can_call(viewer_id, obj)

    def to_representation(self, instance):
        data = super().to_representation(instance)
        viewer_id = self._viewer_id()

        # Blocked (either direction): collapse to a minimal stub -
        # mutual invisibility is the strongest guarantee in the system.
        if viewer_id is not None and profile_permissions.is_blocked_either_direction(
            viewer_id, instance.user_id
        ):
            for field in ("display_name", "bio", "avatar_url", "country", "location_text"):
                data[field] = None
            data["is_online"] = False
            data["last_seen_at"] = None
            data["can_message"] = False
            data["can_call"] = False
            return data

        if viewer_id is not None and not profile_permissions.can_view_profile(viewer_id, instance):
            # Contacts-only or nobody, and viewer doesn't qualify: only
            # the minimal public identity (username/avatar) is shown,
            # matching US-3.2's acceptance criterion.
            data["avatar_url"] = None
            data["bio"] = None
            data["country"] = None
            data["location_text"] = None

        if viewer_id is not None and not profile_permissions.can_view_status(viewer_id, instance):
            data["is_online"] = False
            data["last_seen_at"] = None

        from datetime import timedelta

        from django.utils import timezone

        if not instance.last_seen_at or instance.last_seen_at < timezone.now() - timedelta(minutes=2):
            data["is_online"] = False
        return data


class SearchResultSerializer(serializers.ModelSerializer):
    """Lightweight shape for GET /profiles/search/ results - avatar +
    username + display name only, no bio/location/privacy leakage even
    before a viewer taps through to the full profile (which applies its
    own masking above).
    """

    user_id = serializers.UUIDField(source="user.id", read_only=True)
    avatar_url = serializers.SerializerMethodField()

    class Meta:
        model = Profile
        fields = ["user_id", "username", "display_name", "avatar_url"]

    def get_avatar_url(self, obj):
        request = self.context.get("request")
        if not obj.avatar:
            return None
        url = f"/api/v1/profiles/{obj.user_id}/avatar/?v={int(obj.updated_at.timestamp() * 1000)}"
        return request.build_absolute_uri(url) if request else url


class BlockedUserSerializer(serializers.ModelSerializer):
    user_id = serializers.UUIDField(source="blocked.id", read_only=True)
    username = serializers.CharField(source="blocked.profile.username", read_only=True)
    display_name = serializers.CharField(source="blocked.profile.display_name", read_only=True)

    class Meta:
        model = BlockedUser
        fields = ["id", "user_id", "username", "display_name", "created_at"]
        read_only_fields = fields


class BlockUserRequestSerializer(serializers.Serializer):
    user_id = serializers.UUIDField()

    def validate_user_id(self, value):
        request = self.context["request"]
        if value == request.user.id:
            raise serializers.ValidationError("You cannot block yourself.")
        if not User.objects.filter(id=value).exists():
            raise serializers.ValidationError("User not found.")
        return value


# Exposed so views can reference the choices without importing models
# directly in every module.
PRIVACY_LEVEL_CHOICES = PrivacyLevel.choices
