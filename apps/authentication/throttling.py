"""Scoped throttle classes for sensitive authentication endpoints.

Per /docs/security.md §4:
  - OTP request: 3/hour per phone number, 10/hour per IP
  - Login attempts: 5/15min per account
  - Password reset request: 3/hour per destination

DRF's `ScopedRateThrottle` keys by IP by default; we override
`get_cache_key` on the phone/email-scoped throttles to key by the
*destination* (phone number or email) from the request body instead,
since the goal is "stop hammering one phone number", not just one IP
(an attacker could rotate IPs, or a NAT'd office could share one IP
legitimately).
"""

import re

from django.utils.crypto import salted_hmac
from rest_framework.throttling import SimpleRateThrottle

_RATE_RE = re.compile(r"^(\d+)/(\d*)(s|sec|m|min|h|hour|d|day)$")
_UNIT_SECONDS = {"s": 1, "sec": 1, "m": 60, "min": 60, "h": 3600, "hour": 3600, "d": 86400, "day": 86400}


class _NumericWindowRateMixin:
    """DRF's built-in `parse_rate` only reads the first character of the
    period (so "5/15min" would incorrectly parse as "5 per minute" - it
    ignores the "15"). This mixin supports an optional numeric window
    multiplier, e.g. "5/15min" == 5 requests per 15 minutes, needed for
    the login throttle's 15-minute window (security.md §4).
    """

    def parse_rate(self, rate):
        if rate is None:
            return (None, None)
        match = _RATE_RE.match(rate)
        if not match:
            return super().parse_rate(rate)
        num_requests, window, unit = match.groups()
        multiplier = int(window) if window else 1
        return int(num_requests), _UNIT_SECONDS[unit] * multiplier


class DestinationScopedThrottle(_NumericWindowRateMixin, SimpleRateThrottle):
    """Base class for throttles keyed by a request-body field (phone
    number or email) rather than by IP or authenticated user. Accepts
    either `phone_number` or `email` in the request body, since several
    auth endpoints (OTP request, password reset) support both channels.
    """

    def get_cache_key(self, request, view):
        destination = request.data.get("phone_number") or request.data.get("email")
        if not destination:
            return None  # let serializer validation handle the missing field
        ident = salted_hmac("auth-throttle", str(destination).strip().lower()).hexdigest()
        return self.cache_format % {"scope": self.scope, "ident": ident}


class OTPRequestThrottle(DestinationScopedThrottle):
    """3/hour per phone number (or email) for OTP requests."""

    scope = "otp_request"


class OTPRequestIPThrottle(_NumericWindowRateMixin, SimpleRateThrottle):
    """10/hour per IP for OTP requests - catches an attacker rotating
    destination phone numbers from a single source.
    """

    scope = "otp_request_ip"

    def get_cache_key(self, request, view):
        ident = self.get_ident(request)
        return self.cache_format % {"scope": self.scope, "ident": ident}


class OTPVerifyThrottle(DestinationScopedThrottle):
    """10/hour per destination for OTP verification attempts."""

    scope = "otp_verify"


class LoginThrottle(DestinationScopedThrottle):
    """5 attempts per 15 minutes per phone number for login."""

    scope = "login"


class PasswordResetRequestThrottle(DestinationScopedThrottle):
    """3/hour per destination for password reset requests."""

    scope = "password_reset_request"
