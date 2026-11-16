"""Email recovery stays disabled until real email delivery is configured."""

from django.conf import settings
from django.contrib.auth import get_user_model
from django.contrib.auth.password_validation import validate_password
from django.core.exceptions import ValidationError as DjangoValidationError
from django.db import transaction
from rest_framework import serializers
from rest_framework.permissions import AllowAny
from rest_framework.response import Response
from rest_framework.views import APIView

from .models import OTPPurpose
from .providers import OTPDeliveryError
from .services import OTPRequestError, OTPVerificationError, issue_otp, verify_otp
from .throttling import OTPRequestIPThrottle, OTPVerifyThrottle, PasswordResetRequestThrottle


class EmailRecoveryInput(serializers.Serializer):
    email = serializers.EmailField()


class EmailRecoveryConfirmInput(EmailRecoveryInput):
    code = serializers.RegexField(r"^\d{6}$")
    new_password = serializers.CharField(max_length=128, write_only=True, trim_whitespace=False)


class EmailRecoveryRequestView(APIView):
    authentication_classes = []
    permission_classes = [AllowAny]
    throttle_classes = [PasswordResetRequestThrottle, OTPRequestIPThrottle]

    def post(self, request):
        if not settings.EMAIL_OTP_ENABLED:
            return Response({"detail": "Email recovery is not configured yet."}, status=503)
        serializer = EmailRecoveryInput(data=request.data)
        serializer.is_valid(raise_exception=True)
        email = serializer.validated_data["email"].lower()
        user = (
            get_user_model().objects.filter(email__iexact=email, email_verified=True, is_active=True).first()
        )
        if user:
            try:
                issue_otp(purpose=OTPPurpose.PASSWORD_RESET, email=email, user=user)
            except (OTPRequestError, OTPDeliveryError):
                # Do not reveal registration, verification or per-account cooldown.
                pass
        return Response(
            {"detail": "If an eligible account uses this verified email, a reset code will arrive."}
        )


class EmailRecoveryConfirmView(APIView):
    authentication_classes = []
    permission_classes = [AllowAny]
    throttle_classes = [OTPVerifyThrottle]

    def post(self, request):
        if not settings.EMAIL_OTP_ENABLED:
            return Response({"detail": "Email recovery is not configured yet."}, status=503)
        serializer = EmailRecoveryConfirmInput(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        email = data["email"].lower()
        try:
            validate_password(data["new_password"])
        except DjangoValidationError as exc:
            raise serializers.ValidationError({"new_password": exc.messages}) from exc
        user = (
            get_user_model().objects.filter(email__iexact=email, email_verified=True, is_active=True).first()
        )
        if not user:
            return Response({"detail": "Invalid or expired email code."}, status=400)
        try:
            verify_otp(purpose=OTPPurpose.PASSWORD_RESET, email=email, code=data["code"], user=user)
        except OTPVerificationError:
            return Response({"detail": "Invalid or expired email code."}, status=400)
        with transaction.atomic():
            user = get_user_model().objects.select_for_update().get(pk=user.pk)
            if not user.is_active or not user.email_verified or user.email.lower() != email:
                return Response({"detail": "Account recovery is unavailable."}, status=400)
            user.set_password(data["new_password"])
            user.save(update_fields=["password"])
            for device in user.devices.filter(is_revoked=False):
                device.revoke()
        return Response({"detail": "Password reset. Please sign in again on your devices."})
