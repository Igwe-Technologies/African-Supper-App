"""Password-based launch identities. Linking does not verify ownership."""

import re

from django.contrib.auth import get_user_model
from django.db import IntegrityError, transaction
from rest_framework import serializers
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from .permissions import IsAccountActive
from .serializers import DeviceContextSerializer, UserPublicSerializer
from .throttling import LoginThrottle
from .validators import validate_e164_phone, validate_strong_password

User = get_user_model()


def normalize_phone(value):
    value = re.sub(r"[\s().-]", "", value.strip())
    if value.startswith("00"):
        value = "+" + value[2:]
    return validate_e164_phone(value)


class PhoneField(serializers.CharField):
    def to_internal_value(self, data):
        return normalize_phone(super().to_internal_value(data))


class PhoneRegistrationSerializer(DeviceContextSerializer):
    request_id = serializers.UUIDField(required=False)
    phone_number = PhoneField()
    password = serializers.CharField(write_only=True, validators=[validate_strong_password], max_length=128)
    display_name = serializers.CharField(max_length=80, required=False, allow_blank=True)


class LinkIdentitySerializer(serializers.Serializer):
    current_password = serializers.CharField(write_only=True, max_length=128)
    phone_number = PhoneField(required=False)
    email = serializers.EmailField(required=False)

    def validate_email(self, value):
        return value.strip().lower()

    def validate(self, data):
        if not {"phone_number", "email"}.intersection(data):
            raise serializers.ValidationError("Enter a phone number or email to link.")
        return data


class LinkedIdentityView(APIView):
    permission_classes = [IsAuthenticated, IsAccountActive]
    throttle_classes = [LoginThrottle]

    def get(self, request):
        return Response(UserPublicSerializer(request.user).data)

    def post(self, request):
        serializer = LinkIdentitySerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        try:
            with transaction.atomic():
                user = User.objects.select_for_update().get(pk=request.user.pk)
                if not user.check_password(data["current_password"]):
                    return Response({"detail": "Incorrect current password."}, status=400)
                changed = []
                for field, verified in (("phone_number", "phone_verified"), ("email", "email_verified")):
                    if field not in data:
                        continue
                    value = data[field]
                    current = getattr(user, field)
                    if current and current.lower() == value.lower():
                        continue
                    if current:
                        return Response(
                            {
                                "detail": "This account already has that type of sign-in detail. Replacement requires ownership verification."
                            },
                            status=400,
                        )
                    lookup = {field + ("__iexact" if field == "email" else ""): value}
                    if User.objects.filter(**lookup).exclude(pk=user.pk).exists():
                        return Response(
                            {
                                "detail": "Unable to link these details. Existing accounts cannot be merged here."
                            },
                            status=400,
                        )
                    setattr(user, field, value)
                    setattr(user, verified, False)
                    changed.extend([field, verified])
                if changed:
                    user.save(update_fields=changed)
        except IntegrityError:
            return Response(
                {"detail": "Unable to link these details. Existing accounts cannot be merged here."},
                status=400,
            )
        return Response(UserPublicSerializer(user).data)
