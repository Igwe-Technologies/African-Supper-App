from rest_framework import serializers
from rest_framework.response import Response
from rest_framework.throttling import UserRateThrottle
from rest_framework.views import APIView

from apps.authentication.validators import validate_e164_phone
from apps.core.access import blocked_ids
from apps.profiles.models import Profile


class DiscoveryRequest(serializers.Serializer):
    consent = serializers.BooleanField()
    phone_numbers = serializers.ListField(
        child=serializers.CharField(validators=[validate_e164_phone]), max_length=100, allow_empty=False
    )

    def validate_consent(self, value):
        if not value:
            raise serializers.ValidationError("Explicit permission is required.")
        return value


class DiscoveryThrottle(UserRateThrottle):
    rate = "10/hour"
    scope = "contact_discovery"


class DiscoverContactsView(APIView):
    throttle_classes = [DiscoveryThrottle]

    def post(self, request):
        s = DiscoveryRequest(data=request.data)
        s.is_valid(raise_exception=True)
        profiles = (
            Profile.objects.filter(
                discoverable_by_phone=True,
                user__is_active=True,
                user__phone_number__in=set(s.validated_data["phone_numbers"]),
            )
            .exclude(user_id=request.user.id)
            .exclude(user_id__in=blocked_ids(request.user))
            .select_related("user")
        )
        return Response(
            {
                "matches": [
                    {
                        "phone_number": p.user.phone_number,
                        "phone_verified": p.user.phone_verified,
                        "user_id": str(p.user_id),
                        "username": p.username,
                    }
                    for p in profiles
                ]
            }
        )
