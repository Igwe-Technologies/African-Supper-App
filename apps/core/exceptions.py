"""Centralized DRF exception handling.

Per api.md's documented error envelope:
    { "detail": "human-readable message", "code": "machine_readable_code" }

Every module's API views share this handler via
REST_FRAMEWORK["EXCEPTION_HANDLER"] so error responses are consistent
whether the error comes from authentication, messaging, wallet, etc.
"""

import logging

from django.core.exceptions import ValidationError as DjangoValidationError
from django.http import Http404
from rest_framework import exceptions as drf_exceptions
from rest_framework.response import Response
from rest_framework.views import exception_handler as drf_exception_handler

logger = logging.getLogger("apps.core.exceptions")

# Maps DRF/Django exception classes to a stable machine-readable code.
# Fallback is the lowercased exception class name converted to snake_case-ish.
_EXCEPTION_CODES = {
    drf_exceptions.ValidationError: "validation_error",
    drf_exceptions.AuthenticationFailed: "authentication_failed",
    drf_exceptions.NotAuthenticated: "not_authenticated",
    drf_exceptions.PermissionDenied: "permission_denied",
    drf_exceptions.NotFound: "not_found",
    drf_exceptions.MethodNotAllowed: "method_not_allowed",
    drf_exceptions.Throttled: "throttled",
    drf_exceptions.ParseError: "parse_error",
    Http404: "not_found",
}


def _resolve_code(exc):
    for exc_class, code in _EXCEPTION_CODES.items():
        if isinstance(exc, exc_class):
            return code
    return "error"


def _flatten_detail(detail):
    """DRF validation errors can be nested dict/list structures; flatten
    to a single human-readable string for the top-level `detail` field
    while still allowing consumers to inspect `errors` for field detail.
    """
    if isinstance(detail, (list, tuple)) and detail:
        return str(detail[0])
    if isinstance(detail, dict) and detail:
        first_key = next(iter(detail))
        first_val = detail[first_key]
        if isinstance(first_val, (list, tuple)) and first_val:
            return f"{first_key}: {first_val[0]}"
        return f"{first_key}: {first_val}"
    return str(detail)


def custom_exception_handler(exc, context):
    """Wraps DRF's default handler to enforce the project-wide error
    envelope and to log unexpected (5xx) errors with request context.
    """
    from apps.authentication.providers import OTPDeliveryError

    if isinstance(exc, OTPDeliveryError):
        return Response(
            {
                "detail": "Verification delivery unavailable. Please retry later.",
                "code": "delivery_unavailable",
            },
            status=503,
        )
    if isinstance(exc, DjangoValidationError):
        exc = drf_exceptions.ValidationError("Invalid input.")
    response = drf_exception_handler(exc, context)

    if response is None:
        # Unhandled exception - DRF would otherwise let Django's generic
        # 500 handler take over. Log it with request id for correlation
        # and return a safe, generic envelope (never leak stack traces).
        request = context.get("request")
        request_id = getattr(request, "request_id", None)
        logger.exception("Unhandled exception [%s]", request_id, exc_info=exc)
        return Response(
            {"detail": "An unexpected error occurred.", "code": "internal_error"},
            status=500,
        )

    code = _resolve_code(exc)
    detail = response.data.get("detail") if isinstance(response.data, dict) else None
    message = str(detail) if detail is not None else _flatten_detail(response.data)

    payload = {"detail": message, "code": code}

    # Preserve field-level validation errors for clients that want them,
    # without breaking the flat `detail`/`code` contract other modules rely on.
    if isinstance(response.data, dict) and code == "validation_error":
        payload["errors"] = response.data

    response.data = payload
    return response
