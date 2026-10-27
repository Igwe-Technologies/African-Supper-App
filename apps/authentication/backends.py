"""Every token belongs to a live, revocable session. Legacy tokens require login again."""

from rest_framework_simplejwt.authentication import JWTAuthentication
from rest_framework_simplejwt.exceptions import AuthenticationFailed

from .models import Device


class SessionJWTAuthentication(JWTAuthentication):
    def get_user(self, validated_token):
        user = super().get_user(validated_token)
        if (
            not Device.objects.filter(
                id=validated_token.get("session_id"),
                user=user,
                session_key=validated_token.get("session_key", ""),
                is_revoked=False,
            )
            .exclude(session_key="")
            .exists()
        ):
            raise AuthenticationFailed("Session revoked. Please log in again.")
        return user
