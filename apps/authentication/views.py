"""Authentication API views.

Covers all of Sprint 2's required flows (see /docs/product-backlog.md
Epic 2, /docs/api.md `apps.authentication`): registration, login
(phone/email + OTP), OTP verification, password reset, logout, token
refresh, device/session management, and account activation/deactivation.
"""

from django.contrib.auth import get_user_model
from django.db import IntegrityError, transaction
from rest_framework import status
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView
from rest_framework_simplejwt.exceptions import TokenError
from rest_framework_simplejwt.tokens import RefreshToken

from .models import Device, OTPPurpose
from .permissions import IsAccountActive
from .serializers import (
    AccountDeactivateSerializer,
    DeviceSerializer,
    EmailOTPLoginVerifySerializer,
    EmailOTPRequestSerializer,
    EmailPasswordLoginSerializer,
    EmailVerifyConfirmSerializer,
    LogoutSerializer,
    OTPLoginVerifySerializer,
    OTPRequestSerializer,
    PasswordChangeSerializer,
    PasswordLoginSerializer,
    PasswordResetConfirmSerializer,
    PasswordResetRequestSerializer,
    RegistrationRequestSerializer,
    RegistrationVerifySerializer,
    TokenRefreshRequestSerializer,
    UserPublicSerializer,
)
from .services import (
    OTPRequestError,
    OTPVerificationError,
    issue_otp,
    issue_tokens_for_device,
    verify_otp,
)
from .throttling import (
    LoginThrottle,
    OTPRequestIPThrottle,
    OTPRequestThrottle,
    OTPVerifyThrottle,
    PasswordResetRequestThrottle,
)
from .utils import get_client_ip

User = get_user_model()


def _auth_success_payload(user, access, refresh):
    return {
        "user": UserPublicSerializer(user).data,
        "access": access,
        "refresh": refresh,
    }


# ---------------------------------------------------------------------------
# Registration (US-2.1, US-2.2)
# ---------------------------------------------------------------------------
class RegisterRequestView(APIView):
    """POST /auth/register/ - start registration, sends OTP."""

    authentication_classes = []
    permission_classes = [AllowAny]
    throttle_classes = [OTPRequestThrottle, OTPRequestIPThrottle]

    def post(self, request):
        serializer = RegistrationRequestSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        phone_number = serializer.validated_data["phone_number"]

        try:
            issue_otp(purpose=OTPPurpose.REGISTRATION, phone_number=phone_number)
        except OTPRequestError as exc:
            return Response(
                {"detail": str(exc), "code": "otp_cooldown"}, status=status.HTTP_429_TOO_MANY_REQUESTS
            )

        return Response(
            {"detail": "Verification code sent.", "phone_number": phone_number},
            status=status.HTTP_200_OK,
        )


class RegisterVerifyView(APIView):
    """POST /auth/verify-otp/ (registration purpose) - verify OTP,
    create the account, and return a JWT pair + first device session.
    """

    authentication_classes = []
    permission_classes = [AllowAny]
    throttle_classes = [OTPVerifyThrottle]

    def post(self, request):
        serializer = RegistrationVerifySerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        phone_number = data["phone_number"]

        if User.objects.filter(phone_number=phone_number, phone_verified=True).exists():
            return Response(
                {
                    "detail": "This phone number is already registered. Please log in instead.",
                    "code": "already_registered",
                },
                status=status.HTTP_409_CONFLICT,
            )

        try:
            verify_otp(purpose=OTPPurpose.REGISTRATION, code=data["code"], phone_number=phone_number)
        except OTPVerificationError as exc:
            return Response(
                {"detail": str(exc), "code": "otp_invalid", "attempts_remaining": exc.attempts_remaining},
                status=status.HTTP_400_BAD_REQUEST,
            )

        try:
            with transaction.atomic():
                user, _created = User.objects.get_or_create(
                    phone_number=phone_number,
                    defaults={"email": data.get("email") or None},
                )
                user.phone_verified = True
                if data.get("password"):
                    user.set_password(data["password"])
                if "country_id" in data:
                    user.country_id = data["country_id"]
                user.save()
        except IntegrityError:
            return Response(
                {
                    "detail": "This phone number is already registered. Please log in instead.",
                    "code": "already_registered",
                },
                status=status.HTTP_409_CONFLICT,
            )

        access, refresh, _device = issue_tokens_for_device(
            user=user,
            device_id=data["device_id"],
            platform=data["platform"],
            device_name=data.get("device_name", ""),
            push_token=data.get("push_token", ""),
            ip=get_client_ip(request),
        )
        return Response(_auth_success_payload(user, access, refresh), status=status.HTTP_201_CREATED)


# ---------------------------------------------------------------------------
# OTP login (part of US-2.3)
# ---------------------------------------------------------------------------
class OTPLoginRequestView(APIView):
    """POST /auth/otp/request/ - send a login OTP to an existing,
    verified user. Uses the same generic response whether the phone
    number exists or not, to avoid leaking account existence.
    """

    authentication_classes = []
    permission_classes = [AllowAny]
    throttle_classes = [OTPRequestThrottle, OTPRequestIPThrottle]

    def post(self, request):
        serializer = OTPRequestSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        phone_number = serializer.validated_data["phone_number"]

        user = User.objects.filter(phone_number=phone_number, phone_verified=True).first()
        if user is not None and user.is_active:
            try:
                issue_otp(purpose=OTPPurpose.LOGIN, phone_number=phone_number, user=user)
            except OTPRequestError as exc:
                return Response(
                    {"detail": str(exc), "code": "otp_cooldown"}, status=status.HTTP_429_TOO_MANY_REQUESTS
                )

        # Always return 200 with a generic message (no account enumeration).
        return Response(
            {"detail": "If this phone number is registered, a verification code has been sent."},
            status=status.HTTP_200_OK,
        )


class OTPLoginVerifyView(APIView):
    """POST /auth/otp/verify/ - verify a login OTP and issue a session."""

    authentication_classes = []
    permission_classes = [AllowAny]
    throttle_classes = [OTPVerifyThrottle]

    def post(self, request):
        serializer = OTPLoginVerifySerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        phone_number = data["phone_number"]

        user = User.objects.filter(phone_number=phone_number, phone_verified=True).first()
        if user is None:
            return Response(
                {"detail": "Invalid phone number or code.", "code": "otp_invalid"},
                status=status.HTTP_400_BAD_REQUEST,
            )
        if not user.is_active:
            return Response(
                {"detail": "This account has been deactivated.", "code": "account_deactivated"},
                status=status.HTTP_403_FORBIDDEN,
            )

        try:
            verify_otp(purpose=OTPPurpose.LOGIN, code=data["code"], phone_number=phone_number)
        except OTPVerificationError as exc:
            return Response(
                {"detail": str(exc), "code": "otp_invalid", "attempts_remaining": exc.attempts_remaining},
                status=status.HTTP_400_BAD_REQUEST,
            )

        access, refresh, _device = issue_tokens_for_device(
            user=user,
            device_id=data["device_id"],
            platform=data["platform"],
            device_name=data.get("device_name", ""),
            push_token=data.get("push_token", ""),
            ip=get_client_ip(request),
        )
        return Response(_auth_success_payload(user, access, refresh), status=status.HTTP_200_OK)


# ---------------------------------------------------------------------------
# Password login (US-2.3)
# ---------------------------------------------------------------------------
class PasswordLoginView(APIView):
    """POST /auth/login/ - login with phone number + password."""

    authentication_classes = []
    permission_classes = [AllowAny]
    throttle_classes = [LoginThrottle]

    def post(self, request):
        from .identity import normalize_phone

        payload = request.data.copy()
        if isinstance(payload.get("phone_number"), str):
            payload["phone_number"] = normalize_phone(payload["phone_number"])
        serializer = PasswordLoginSerializer(data=payload)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        phone_number = data["phone_number"]

        user = User.objects.filter(phone_number=phone_number).first()
        # Constant-shape error whether the account doesn't exist or the
        # password is wrong - avoids leaking which case occurred.
        generic_error = Response(
            {"detail": "Incorrect phone number or password.", "code": "invalid_credentials"},
            status=status.HTTP_401_UNAUTHORIZED,
        )
        if user is None or not user.check_password(data["password"]):
            return generic_error
        if not user.is_active:
            return Response(
                {"detail": "This account has been deactivated.", "code": "account_deactivated"},
                status=status.HTTP_403_FORBIDDEN,
            )

        access, refresh, _device = issue_tokens_for_device(
            user=user,
            device_id=data["device_id"],
            platform=data["platform"],
            device_name=data.get("device_name", ""),
            push_token=data.get("push_token", ""),
            ip=get_client_ip(request),
        )
        return Response(_auth_success_payload(user, access, refresh), status=status.HTTP_200_OK)


# ---------------------------------------------------------------------------
# Email authentication (US-2.3 email variant)
# ---------------------------------------------------------------------------
class EmailOTPLoginRequestView(APIView):
    """POST /auth/email/otp/request/ - send a login OTP to an existing,
    email-verified user. Same generic-response pattern as the phone OTP
    login request, to avoid leaking account existence.
    """

    authentication_classes = []
    permission_classes = [AllowAny]
    throttle_classes = [OTPRequestThrottle, OTPRequestIPThrottle]

    def post(self, request):
        serializer = EmailOTPRequestSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        email = serializer.validated_data["email"]

        user = User.objects.filter(email=email, email_verified=True).first()
        if user is not None and user.is_active:
            try:
                issue_otp(purpose=OTPPurpose.EMAIL_LOGIN, email=email, user=user)
            except OTPRequestError as exc:
                return Response(
                    {"detail": str(exc), "code": "otp_cooldown"}, status=status.HTTP_429_TOO_MANY_REQUESTS
                )

        return Response(
            {"detail": "If this email is registered, a verification code has been sent."},
            status=status.HTTP_200_OK,
        )


class EmailOTPLoginVerifyView(APIView):
    """POST /auth/email/otp/verify/ - verify an email login OTP and issue
    a session.
    """

    authentication_classes = []
    permission_classes = [AllowAny]
    throttle_classes = [OTPVerifyThrottle]

    def post(self, request):
        serializer = EmailOTPLoginVerifySerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        email = data["email"]

        user = User.objects.filter(email=email, email_verified=True).first()
        if user is None:
            return Response(
                {"detail": "Invalid email or code.", "code": "otp_invalid"},
                status=status.HTTP_400_BAD_REQUEST,
            )
        if not user.is_active:
            return Response(
                {"detail": "This account has been deactivated.", "code": "account_deactivated"},
                status=status.HTTP_403_FORBIDDEN,
            )

        try:
            verify_otp(purpose=OTPPurpose.EMAIL_LOGIN, code=data["code"], email=email)
        except OTPVerificationError as exc:
            return Response(
                {"detail": str(exc), "code": "otp_invalid", "attempts_remaining": exc.attempts_remaining},
                status=status.HTTP_400_BAD_REQUEST,
            )

        access, refresh, _device = issue_tokens_for_device(
            user=user,
            device_id=data["device_id"],
            platform=data["platform"],
            device_name=data.get("device_name", ""),
            push_token=data.get("push_token", ""),
            ip=get_client_ip(request),
        )
        return Response(_auth_success_payload(user, access, refresh), status=status.HTTP_200_OK)


class EmailPasswordLoginView(APIView):
    """POST /auth/email/login/ - login with email + password."""

    authentication_classes = []
    permission_classes = [AllowAny]
    throttle_classes = [LoginThrottle]

    def post(self, request):
        serializer = EmailPasswordLoginSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        email = data["email"]

        user = User.objects.filter(email__iexact=email).first()
        # Constant-shape error whether the account doesn't exist or the
        # password is wrong - avoids leaking which case occurred.
        generic_error = Response(
            {"detail": "Incorrect email or password.", "code": "invalid_credentials"},
            status=status.HTTP_401_UNAUTHORIZED,
        )
        if user is None or not user.has_usable_password() or not user.check_password(data["password"]):
            return generic_error
        if not user.is_active:
            return Response(
                {"detail": "This account has been deactivated.", "code": "account_deactivated"},
                status=status.HTTP_403_FORBIDDEN,
            )

        access, refresh, _device = issue_tokens_for_device(
            user=user,
            device_id=data["device_id"],
            platform=data["platform"],
            device_name=data.get("device_name", ""),
            push_token=data.get("push_token", ""),
            ip=get_client_ip(request),
        )
        return Response(_auth_success_payload(user, access, refresh), status=status.HTTP_200_OK)


class EmailVerifyRequestView(APIView):
    """POST /auth/email/verify/request/ - send a verification OTP to the
    authenticated user's own email address (or a new email they want to
    attach to their account). Requires authentication since this action
    is scoped to "my account", not a public lookup.
    """

    permission_classes = [IsAuthenticated, IsAccountActive]
    throttle_classes = [OTPRequestThrottle, OTPRequestIPThrottle]

    def post(self, request):
        serializer = EmailOTPRequestSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        email = serializer.validated_data["email"]

        if User.objects.filter(email=email).exclude(pk=request.user.pk).exists():
            return Response(
                {"detail": "This email is already registered to another account.", "code": "email_taken"},
                status=status.HTTP_409_CONFLICT,
            )

        try:
            issue_otp(purpose=OTPPurpose.EMAIL_VERIFICATION, email=email, user=request.user)
        except OTPRequestError as exc:
            return Response(
                {"detail": str(exc), "code": "otp_cooldown"}, status=status.HTTP_429_TOO_MANY_REQUESTS
            )

        return Response({"detail": "Verification code sent.", "email": email}, status=status.HTTP_200_OK)


class EmailVerifyConfirmView(APIView):
    """POST /auth/email/verify/confirm/ - verify the OTP and mark the
    authenticated user's email as verified (attaching it if it wasn't
    already set, e.g. adding an email to a phone-only account).
    """

    permission_classes = [IsAuthenticated, IsAccountActive]
    throttle_classes = [OTPVerifyThrottle]

    def post(self, request):
        serializer = EmailVerifyConfirmSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        email = data["email"]

        if User.objects.filter(email=email).exclude(pk=request.user.pk).exists():
            return Response(
                {"detail": "This email is already registered to another account.", "code": "email_taken"},
                status=status.HTTP_409_CONFLICT,
            )

        try:
            verify_otp(
                purpose=OTPPurpose.EMAIL_VERIFICATION, code=data["code"], email=email, user=request.user
            )
        except OTPVerificationError as exc:
            return Response(
                {"detail": str(exc), "code": "otp_invalid", "attempts_remaining": exc.attempts_remaining},
                status=status.HTTP_400_BAD_REQUEST,
            )

        try:
            with transaction.atomic():
                request.user.email = email
                request.user.email_verified = True
                request.user.save(update_fields=["email", "email_verified"])
        except IntegrityError:
            return Response({"detail": "Email unavailable.", "code": "email_taken"}, status=409)

        return Response(UserPublicSerializer(request.user).data, status=status.HTTP_200_OK)


# ---------------------------------------------------------------------------
# Token refresh / logout (US-2.5)
# ---------------------------------------------------------------------------
class TokenRefreshView(APIView):
    """POST /auth/token/refresh/ - exchange a refresh token for a new
    access/refresh pair. Also keeps the owning `Device` row's stored
    JTI in sync with the newly-rotated refresh token so a later
    "revoke this device" call blacklists the token actually in use.
    """

    authentication_classes = []
    permission_classes = [AllowAny]

    def post(self, request):
        serializer = TokenRefreshRequestSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        try:
            old_refresh = RefreshToken(serializer.validated_data["refresh"])
        except TokenError as exc:
            return Response(
                {"detail": str(exc), "code": "token_invalid"}, status=status.HTTP_401_UNAUTHORIZED
            )

        with transaction.atomic():
            device = (
                Device.objects.select_for_update()
                .filter(
                    pk=old_refresh.get("session_id"),
                    refresh_token_jti=str(old_refresh["jti"]),
                    session_key=old_refresh.get("session_key", ""),
                    user_id=old_refresh["user_id"],
                    user__is_active=True,
                    is_revoked=False,
                )
                .exclude(session_key="")
                .first()
            )
            if device is None:
                return Response({"detail": "Session revoked.", "code": "token_invalid"}, status=401)
            old_refresh.blacklist()
            new_refresh = RefreshToken.for_user(device.user)
            new_refresh["session_id"] = str(device.id)
            new_refresh["session_key"] = device.session_key
            device.refresh_token_jti = str(new_refresh["jti"])
            device.save(update_fields=["refresh_token_jti"])
        return Response({"access": str(new_refresh.access_token), "refresh": str(new_refresh)})


class LogoutView(APIView):
    """POST /auth/logout/ - blacklist the current refresh token and mark
    the owning device session revoked.
    """

    permission_classes = [IsAuthenticated, IsAccountActive]

    def post(self, request):
        serializer = LogoutSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        try:
            token = RefreshToken(serializer.validated_data["refresh"])
        except TokenError:
            return Response({"detail": "Logged out."}, status=status.HTTP_200_OK)

        if str(token["user_id"]) != str(request.user.id):
            return Response({"detail": "Invalid session."}, status=403)
        jti = str(token["jti"])
        Device.objects.filter(user=request.user, refresh_token_jti=jti).update(
            is_revoked=True, refresh_token_jti=""
        )
        try:
            token.blacklist()
        except AttributeError:
            pass

        return Response({"detail": "Logged out."}, status=status.HTTP_200_OK)


# ---------------------------------------------------------------------------
# Password reset (forgot password, US-2.3 support flow)
# ---------------------------------------------------------------------------
class PasswordResetRequestView(APIView):
    """POST /auth/password/reset/request/ - send a password-reset OTP."""

    authentication_classes = []
    permission_classes = [AllowAny]
    throttle_classes = [PasswordResetRequestThrottle, OTPRequestIPThrottle]

    def post(self, request):
        serializer = PasswordResetRequestSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        phone_number = serializer.validated_data["phone_number"]

        user = User.objects.filter(phone_number=phone_number).first()
        if user is not None:
            try:
                issue_otp(purpose=OTPPurpose.PASSWORD_RESET, phone_number=phone_number, user=user)
            except OTPRequestError as exc:
                return Response(
                    {"detail": str(exc), "code": "otp_cooldown"}, status=status.HTTP_429_TOO_MANY_REQUESTS
                )

        return Response(
            {"detail": "If this phone number is registered, a reset code has been sent."},
            status=status.HTTP_200_OK,
        )


class PasswordResetConfirmView(APIView):
    """POST /auth/password/reset/confirm/ - verify OTP and set a new
    password. All existing sessions/devices are revoked so a
    compromised account can't stay accessible via an old session.
    """

    authentication_classes = []
    permission_classes = [AllowAny]
    throttle_classes = [OTPVerifyThrottle]

    def post(self, request):
        serializer = PasswordResetConfirmSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        phone_number = data["phone_number"]

        user = User.objects.filter(phone_number=phone_number).first()
        if user is None:
            return Response(
                {"detail": "Invalid phone number or code.", "code": "otp_invalid"},
                status=status.HTTP_400_BAD_REQUEST,
            )

        try:
            verify_otp(purpose=OTPPurpose.PASSWORD_RESET, code=data["code"], phone_number=phone_number)
        except OTPVerificationError as exc:
            return Response(
                {"detail": str(exc), "code": "otp_invalid", "attempts_remaining": exc.attempts_remaining},
                status=status.HTTP_400_BAD_REQUEST,
            )

        with transaction.atomic():
            user.set_password(data["new_password"])
            user.save(update_fields=["password"])
            for device in user.devices.filter(is_revoked=False):
                device.revoke()

        return Response(
            {"detail": "Password reset successful. Please log in again."}, status=status.HTTP_200_OK
        )


class PasswordChangeView(APIView):
    """POST /auth/password/change/ - authenticated in-app password
    change (requires current password).
    """

    permission_classes = [IsAuthenticated, IsAccountActive]

    def post(self, request):
        serializer = PasswordChangeSerializer(data=request.data, context={"request": request})
        serializer.is_valid(raise_exception=True)

        request.user.set_password(serializer.validated_data["new_password"])
        request.user.save(update_fields=["password"])
        for device in request.user.devices.filter(is_revoked=False):
            device.revoke()
        return Response(
            {"detail": "Password changed successfully. Please log in again."}, status=status.HTTP_200_OK
        )


# ---------------------------------------------------------------------------
# Current user
# ---------------------------------------------------------------------------
class MeView(APIView):
    """GET /auth/me/ - the authenticated user's own account record."""

    permission_classes = [IsAuthenticated, IsAccountActive]

    def get(self, request):
        data = dict(UserPublicSerializer(request.user).data)
        data["capabilities"] = {
            "moderation": request.user.has_perm("moderation.view_report"),
            "moderation_change": request.user.has_perm("moderation.change_report"),
            "hide_posts": request.user.has_perm("social.change_post"),
            "hide_listings": request.user.has_perm("marketplace.change_listing"),
            "analytics": request.user.is_superuser,
        }
        return Response(data, status=status.HTTP_200_OK)


# ---------------------------------------------------------------------------
# Device / session management (US-2.4)
# ---------------------------------------------------------------------------
class DeviceListView(APIView):
    """GET /auth/devices/ - list this user's active (non-revoked)
    sessions. Accepts an optional `?device_id=` query param so the
    client can flag which entry is "this device" in the UI.
    """

    permission_classes = [IsAuthenticated, IsAccountActive]

    def get(self, request):
        devices = request.user.devices.filter(is_revoked=False).order_by("-last_seen_at")
        current_device_id = request.query_params.get("device_id")
        serializer = DeviceSerializer(devices, many=True, context={"current_device_id": current_device_id})
        return Response(serializer.data, status=status.HTTP_200_OK)


class DeviceRevokeView(APIView):
    """DELETE /auth/devices/{id}/ - revoke a specific session."""

    permission_classes = [IsAuthenticated, IsAccountActive]

    def delete(self, request, device_id):
        device = Device.objects.filter(id=device_id, user=request.user, is_revoked=False).first()
        if device is None:
            return Response(
                {"detail": "Session not found.", "code": "not_found"}, status=status.HTTP_404_NOT_FOUND
            )
        device.revoke()
        return Response(status=status.HTTP_204_NO_CONTENT)


# ---------------------------------------------------------------------------
# Account activation/deactivation
# ---------------------------------------------------------------------------
class AccountDeactivateView(APIView):
    """POST /auth/account/deactivate/ - self-service deactivation.
    Revokes every session so the account is immediately unusable, per
    security.md's "suspend => immediately logged out everywhere" rule
    applied to self-deactivation as well as moderator-driven suspension.
    """

    permission_classes = [IsAuthenticated, IsAccountActive]

    def post(self, request):
        serializer = AccountDeactivateSerializer(data=request.data, context={"request": request})
        serializer.is_valid(raise_exception=True)

        with transaction.atomic():
            request.user.is_active = False
            request.user.save(update_fields=["is_active"])
            for device in request.user.devices.filter(is_revoked=False):
                device.revoke()

        return Response({"detail": "Account deactivated."}, status=status.HTTP_200_OK)


class AccountReactivateRequestView(APIView):
    """POST /auth/account/reactivate/request/ - send an OTP to reactivate
    a deactivated account. Deliberately does not require IsAuthenticated
    (a deactivated user cannot obtain a usable access token in the first
    place via JWTAuthentication's is_active check), only that the phone
    number belongs to an existing, deactivated account.
    """

    authentication_classes = []
    permission_classes = [AllowAny]
    throttle_classes = [OTPRequestThrottle, OTPRequestIPThrottle]

    def post(self, request):
        serializer = OTPRequestSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        phone_number = serializer.validated_data["phone_number"]

        user = User.objects.filter(
            phone_number=phone_number, is_active=False, deletionrequest__isnull=True
        ).first()
        if user is not None:
            try:
                issue_otp(purpose=OTPPurpose.REACTIVATION, phone_number=phone_number, user=user)
            except OTPRequestError as exc:
                return Response(
                    {"detail": str(exc), "code": "otp_cooldown"}, status=status.HTTP_429_TOO_MANY_REQUESTS
                )

        return Response(
            {"detail": "If this account exists and is deactivated, a reactivation code has been sent."},
            status=status.HTTP_200_OK,
        )


class AccountReactivateConfirmView(APIView):
    """POST /auth/account/reactivate/confirm/ - verify OTP and
    reactivate the account, issuing a fresh session."""

    authentication_classes = []
    permission_classes = [AllowAny]
    throttle_classes = [OTPVerifyThrottle]

    def post(self, request):
        serializer = OTPLoginVerifySerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        phone_number = data["phone_number"]

        user = User.objects.filter(
            phone_number=phone_number, is_active=False, deletionrequest__isnull=True
        ).first()
        if user is None:
            return Response(
                {"detail": "Invalid phone number or code.", "code": "otp_invalid"},
                status=status.HTTP_400_BAD_REQUEST,
            )

        try:
            verify_otp(purpose=OTPPurpose.REACTIVATION, code=data["code"], phone_number=phone_number)
        except OTPVerificationError as exc:
            return Response(
                {"detail": str(exc), "code": "otp_invalid", "attempts_remaining": exc.attempts_remaining},
                status=status.HTTP_400_BAD_REQUEST,
            )

        user.is_active = True
        user.save(update_fields=["is_active"])

        access, refresh, _device = issue_tokens_for_device(
            user=user,
            device_id=data["device_id"],
            platform=data["platform"],
            device_name=data.get("device_name", ""),
            push_token=data.get("push_token", ""),
            ip=get_client_ip(request),
        )
        return Response(_auth_success_payload(user, access, refresh), status=status.HTTP_200_OK)


class EmailRegistrationView(APIView):
    """Launch signup without OTP. Does NOT attest ownership of the email address."""

    authentication_classes = []
    permission_classes = [AllowAny]
    throttle_classes = [LoginThrottle]

    identity_field = "email"

    def registration_serializer(self):
        from .serializers import EmailRegistrationSerializer

        return EmailRegistrationSerializer

    def post(self, request):
        serializer = self.registration_serializer()(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        if User.objects.filter(
            **{
                self.identity_field
                + ("__iexact" if self.identity_field == "email" else ""): data[self.identity_field]
            }
        ).exists():
            return Response(
                {
                    "detail": "Unable to create this account. Try signing in or use another phone number or email."
                },
                status=400,
            )
        try:
            with transaction.atomic():
                user = User.objects.create_user(
                    **{self.identity_field: data[self.identity_field]}, password=data["password"]
                )
                user.profile.display_name = data["display_name"]
                user.profile.save(update_fields=["display_name"])
                access, refresh, _ = issue_tokens_for_device(
                    user=user,
                    device_id=data["device_id"],
                    platform=data["platform"],
                    device_name=data.get("device_name", ""),
                    ip=get_client_ip(request),
                )
        except IntegrityError:
            return Response(
                {
                    "detail": "Unable to create this account. Try signing in or use another phone number or email."
                },
                status=400,
            )
        return Response(_auth_success_payload(user, access, refresh), status=201)


class PhonePasswordRegistrationView(EmailRegistrationView):
    """Signup with a phone and password; no OTP or ownership assertion."""

    identity_field = "phone_number"

    def registration_serializer(self):
        from .identity import PhoneRegistrationSerializer

        return PhoneRegistrationSerializer
