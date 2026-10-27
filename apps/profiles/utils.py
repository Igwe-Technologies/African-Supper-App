"""Helpers for profile creation - username generation."""

import re
import secrets

from .models import Profile

_NON_ALNUM_RE = re.compile(r"[^a-z0-9]+")


def generate_unique_username(phone_number: str) -> str:
    """Generate an opaque handle without exposing any part of a phone number."""
    while True:
        candidate = "user" + secrets.token_hex(6)
        if not Profile.objects.filter(username=candidate).exists():
            return candidate


def normalize_username(value: str) -> str:
    return value.strip().lower()
