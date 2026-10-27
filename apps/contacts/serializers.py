from django.contrib.auth import get_user_model
from rest_framework import serializers

from apps.profiles.models import Profile

from .models import Contact

User = get_user_model()


class ContactSerializer(serializers.ModelSerializer):
    """Read shape for a contact - includes a snapshot of the contact's
    current public profile fields (username/display_name/avatar) so the
    Flutter contacts list doesn't need a second round-trip per row.
    """

    user_id = serializers.UUIDField(source="contact_user.id", read_only=True)
    username = serializers.SerializerMethodField()
    display_name = serializers.SerializerMethodField()
    avatar_url = serializers.SerializerMethodField()
    is_online = serializers.SerializerMethodField()

    class Meta:
        model = Contact
        fields = [
            "id",
            "user_id",
            "alias",
            "username",
            "display_name",
            "avatar_url",
            "is_online",
            "created_at",
        ]
        read_only_fields = ["id", "created_at"]

    def _profile(self, obj) -> Profile | None:
        return getattr(obj.contact_user, "profile", None)

    def get_username(self, obj):
        profile = self._profile(obj)
        return profile.username if profile else None

    def get_display_name(self, obj):
        profile = self._profile(obj)
        return profile.display_name if profile else None

    def get_avatar_url(self, obj):
        profile = self._profile(obj)
        if not profile or not profile.avatar:
            return None
        request = self.context.get("request")
        url = f"/api/v1/profiles/{profile.user_id}/avatar/"
        return request.build_absolute_uri(url) if request else url

    def get_is_online(self, obj):
        profile = self._profile(obj)
        from apps.profiles.permissions import can_view_status

        request = self.context.get("request")
        return bool(profile and request and can_view_status(request.user.id, profile) and profile.is_online)


class ContactCreateSerializer(serializers.Serializer):
    """Add a contact by user_id or by username - the Flutter "add
    contact" flow supports searching by username (see apps.profiles
    search) then adding by the resolved user_id, but also accepts a
    direct username to keep the API convenient for other clients.
    """

    user_id = serializers.UUIDField(required=False)
    username = serializers.CharField(required=False, max_length=20)
    alias = serializers.CharField(required=False, allow_blank=True, max_length=50, default="")

    def validate(self, attrs):
        if not attrs.get("user_id") and not attrs.get("username"):
            raise serializers.ValidationError("Provide either user_id or username.")
        return attrs

    def resolve_user(self):
        user_id = self.validated_data.get("user_id")
        if user_id:
            try:
                return User.objects.get(id=user_id)
            except User.DoesNotExist:
                raise serializers.ValidationError({"user_id": "User not found."})
        from apps.profiles.utils import normalize_username

        username = normalize_username(self.validated_data["username"])
        try:
            return Profile.objects.select_related("user").get(username=username).user
        except Profile.DoesNotExist:
            raise serializers.ValidationError({"username": "User not found."})


class ContactUpdateSerializer(serializers.ModelSerializer):
    class Meta:
        model = Contact
        fields = ["alias"]
