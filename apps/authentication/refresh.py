"""Recover a lost refresh response without allowing unrestricted token reuse."""

import hashlib
import secrets

from django.db import transaction
from rest_framework_simplejwt.exceptions import TokenError
from rest_framework_simplejwt.tokens import RefreshToken, UntypedToken

from .models import Device
from .serializers import session_user_data


def digest(value):
    return hashlib.sha256(value.encode("utf-8")).hexdigest()


def response_for(claims, user=None):
    token = RefreshToken()
    token.payload = dict(sorted(claims.items()))
    payload = {"access": str(token.access_token), "refresh": str(token)}
    if user is not None:
        payload["user"] = session_user_data(user)
    return payload


def rotate_session(raw_token, request_id="", *, include_user=False):
    # Verify signature and expiry even for a retry. Blacklist bypass below is
    # restricted to the exact previous token AND a client-generated retry secret.
    verified = UntypedToken(raw_token)
    if verified.get("token_type") != "refresh":
        raise TokenError("Expected refresh token")
    try:
        session_id = verified["session_id"]
        session_key = verified["session_key"]
        user_id = verified["user_id"]
        jti = verified["jti"]
    except KeyError as exc:
        raise TokenError("Missing session claims") from exc
    if not session_key:
        raise TokenError("Missing session key")

    with transaction.atomic():
        device = (
            Device.objects.select_for_update()
            .filter(
                pk=session_id,
                session_key=session_key,
                user_id=user_id,
                user__is_active=True,
                is_revoked=False,
            )
            .first()
        )
        if device is None:
            raise TokenError("Session revoked")
        if device.refresh_token_jti != jti:
            claims = device.refresh_retry_claims
            if (
                request_id
                and claims
                and claims.get("jti") == device.refresh_token_jti
                and claims.get("session_key") == device.session_key
                and secrets.compare_digest(device.refresh_retry_token_hash, digest(raw_token))
                and secrets.compare_digest(device.refresh_retry_key_hash, digest(request_id))
            ):
                return response_for(claims, device.user if include_user else None)
            raise TokenError("Refresh already used")

        current = RefreshToken(raw_token)  # Normal blacklist check for a new rotation.
        current.blacklist()
        replacement = RefreshToken.for_user(device.user)
        replacement["session_id"] = str(device.id)
        replacement["session_key"] = device.session_key
        device.refresh_token_jti = str(replacement["jti"])
        device.refresh_retry_token_hash = digest(raw_token) if request_id else ""
        device.refresh_retry_key_hash = digest(request_id) if request_id else ""
        device.refresh_retry_claims = dict(replacement.payload) if request_id else {}
        device.signup_retry_key_hash = ""
        device.signup_retry_until = None
        device.save(
            update_fields=[
                "refresh_token_jti",
                "refresh_retry_token_hash",
                "refresh_retry_key_hash",
                "refresh_retry_claims",
                "signup_retry_key_hash",
                "signup_retry_until",
            ]
        )
        return response_for(replacement.payload, device.user if include_user else None)
