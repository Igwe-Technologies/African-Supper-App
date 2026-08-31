"""Helpers for profile creation - username generation."""

import re
import secrets

from .models import Profile

_NON_ALNUM_RE = re.compile(r"[^a-z0-9]+")


def _base_username_from_phone(phone_number: str) -> str:
    """Derives a starting-point username from a phone number, e.g.
    "+23276000001" -> "user76000001" (last 8 digits, prefixed so it never
    starts with a digit-only ambiguous string and always satisfies the
    3-20 char / lowercase-alnum-underscore constraint).
    """

    digits = re.sub(r"\D", "", phone_number)
    tail = digits[-8:] if len(digits) >= 8 else digits
    candidate = f"user{tail}"
    return candidate[:20] if candidate else "user"


def generate_unique_username(phone_number: str) -> str:
    """Generates a unique, valid username for a newly-registered user.

    Tries a deterministic phone-derived handle first (nice for the user -
    "userXXXXXXXX" is memorable-ish); falls back to random suffixes on
    collision, and finally to a fully random handle if the phone-derived
    base is somehow exhausted (astronomically unlikely, but avoids ever
    raising instead of registering a user).
    """

    base = _base_username_from_phone(phone_number)
    candidate = base
    if not Profile.objects.filter(username=candidate).exists():
        return candidate

    for _ in range(20):
        suffix = secrets.token_hex(2)  # 4 hex chars
        candidate = f"{base[:15]}{suffix}"[:20]
        if not Profile.objects.filter(username=candidate).exists():
            return candidate

    # Extremely unlikely fallback: fully random handle.
    while True:
        candidate = f"user{secrets.token_hex(6)}"[:20]
        if not Profile.objects.filter(username=candidate).exists():
            return candidate


def normalize_username(value: str) -> str:
    return value.strip().lower()
