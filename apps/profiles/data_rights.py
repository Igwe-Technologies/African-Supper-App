"""Authenticated, paginated access to a user's own data; verified deletion."""

from django.contrib.auth import get_user_model
from django.db import transaction
from rest_framework import serializers
from rest_framework.exceptions import ValidationError
from rest_framework.response import Response
from rest_framework.throttling import UserRateThrottle
from rest_framework.views import APIView

from apps.authentication.models import OTPPurpose
from apps.authentication.services import OTPRequestError, OTPVerificationError, issue_otp, verify_otp
from apps.authentication.throttling import OTPRequestIPThrottle, OTPVerifyThrottle

from .models import DeletionRequest
from .serializers import MyProfileSerializer


class ExportThrottle(UserRateThrottle):
    rate = "10/hour"
    scope = "data_export"


class ExportDataView(APIView):
    throttle_classes = [ExportThrottle]

    def get(self, request):
        # Explicit allowlist; never include hashes, OTPs, tokens or other users' address books.
        from apps.contacts.models import Contact
        from apps.messaging.models import Message
        from apps.notifications.models import BirthdayPreference
        from apps.social.models import Post

        resources = {
            "posts": (Post.objects.filter(author=request.user), ["id", "body", "audience", "created_at"]),
            "sent_messages": (
                Message.objects.filter(sender=request.user, is_deleted=False),
                ["id", "conversation_id", "body", "created_at"],
            ),
            "birthday": (
                BirthdayPreference.objects.filter(user=request.user),
                ["month", "day", "remind_me", "share_in_groups"],
            ),
            "contacts": (
                Contact.objects.filter(owner=request.user),
                ["id", "contact_user_id", "alias", "created_at"],
            ),
        }
        resource = request.query_params.get("resource", "profile")
        if resource == "profile":
            return Response(MyProfileSerializer(request.user.profile, context={"request": request}).data)
        if resource not in resources:
            raise ValidationError("Unknown export resource.")
        offset = serializers.IntegerField(min_value=0).run_validation(request.query_params.get("offset", 0))
        qs, fields = resources[resource]
        rows = list(qs.order_by("pk").values(*fields)[offset : offset + 101])
        return Response({"results": rows[:100], "next_offset": offset + 100 if len(rows) > 100 else None})


class DeletionCodeView(APIView):
    throttle_classes = [OTPRequestIPThrottle]

    def post(self, request):
        try:
            issue_otp(
                purpose=OTPPurpose.ACCOUNT_DELETION, phone_number=request.user.phone_number, user=request.user
            )
        except OTPRequestError:
            raise ValidationError("Please wait before requesting another code.")
        return Response({"detail": "Verification code sent to your registered phone."})


class DeleteAccountView(APIView):
    throttle_classes = [OTPVerifyThrottle]

    def post(self, request):
        if "password" in request.data:
            password = serializers.CharField(max_length=128).run_validation(request.data.get("password"))
            if not request.user.check_password(password):
                raise ValidationError("Incorrect password.")
        else:
            code = serializers.CharField(max_length=10).run_validation(request.data.get("code"))
            try:
                verify_otp(
                    purpose=OTPPurpose.ACCOUNT_DELETION,
                    phone_number=request.user.phone_number,
                    code=code,
                    user=request.user,
                )
            except OTPVerificationError:
                raise ValidationError("Invalid or expired verification code.")
        with transaction.atomic():
            user = get_user_model().objects.select_for_update().get(pk=request.user.pk)
            DeletionRequest.objects.get_or_create(user=user)
            user.is_active = False
            user.save(update_fields=["is_active"])
            for device in user.devices.filter(is_revoked=False):
                device.revoke()
        return Response(
            {
                "detail": "Account disabled. Personal data deletion is queued; required transaction records are retained."
            },
            status=202,
        )
