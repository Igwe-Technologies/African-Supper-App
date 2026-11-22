"""Replay a just-created device session after a lost signup response."""

from datetime import timedelta

from django.db import transaction
from django.utils import timezone
from rest_framework_simplejwt.exceptions import TokenError
from rest_framework_simplejwt.token_blacklist.models import OutstandingToken
from rest_framework_simplejwt.tokens import RefreshToken

from .models import Device
from .refresh import digest


def allow_signup_retry(device, request_id):
    if request_id is not None:
        device.signup_retry_key_hash = digest(str(request_id))
        device.signup_retry_until = timezone.now() + timedelta(minutes=15)
        device.save(update_fields=["signup_retry_key_hash", "signup_retry_until"])


@transaction.atomic
def replay_signup(user, data):
    request_id = data.get("request_id")
    if request_id is None or user is None:
        return None
    device = (
        Device.objects.select_for_update()
        .filter(
            user=user,
            user__is_active=True,
            device_id=data["device_id"],
            platform=data["platform"],
            is_revoked=False,
            signup_retry_key_hash=digest(str(request_id)),
            signup_retry_until__gt=timezone.now(),
        )
        .first()
    )
    if device is None or not user.check_password(data["password"]):
        return None
    outstanding = OutstandingToken.objects.filter(jti=device.refresh_token_jti, user=user).first()
    if outstanding is None or not device.session_key:
        return None
    try:
        token = RefreshToken(outstanding.token)
    except TokenError:
        return None
    token["session_id"] = str(device.id)
    token["session_key"] = device.session_key
    return str(token.access_token), str(token)
