"""Shared input validators for authentication serializers.

Centralized here so every serializer (register, login, password reset)
validates phone numbers/passwords identically (security.md §4: "input
validation via DRF serializers on every endpoint").
"""

import re

from django.contrib.auth.password_validation import validate_password as django_validate_password
from django.core.exceptions import ValidationError as DjangoValidationError
from rest_framework import serializers

# E.164: + followed by 8-15 digits (matches apps.users.models.User docstring
# convention, e.g. +23276000000).
E164_RE = re.compile(r"^\+[1-9]\d{7,14}$")


def validate_e164_phone(value: str) -> str:
    if not E164_RE.match(value):
        raise serializers.ValidationError(
            "Enter a valid phone number in international format, e.g. +23276000000."
        )
    return value


def validate_strong_password(value: str) -> str:
    """Delegates to Django's configured AUTH_PASSWORD_VALIDATORS so the
    rules stay defined in exactly one place (config/settings/base.py).
    """
    try:
        django_validate_password(value)
    except DjangoValidationError as exc:
        raise serializers.ValidationError(list(exc.messages)) from exc
    return value
