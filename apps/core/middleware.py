"""Cross-cutting middleware shared by every module.

Kept in apps.core (per the modular monolith convention: shared plumbing
lives here, not duplicated per-app) so request tracing and error
handling behave identically across authentication, messaging, wallet,
etc. as those modules are built out in later sprints.
"""

import logging
import time
import uuid

logger = logging.getLogger("apps.core.request")


class RequestIDMiddleware:
    """Attaches a unique request ID to every request/response and logs
    basic request timing.

    The request ID is echoed back in the `X-Request-ID` response header
    so mobile app logs and backend logs can be correlated when debugging
    an issue reported by a user - especially useful once real-time
    (messaging/calls) and financial (wallet/ledger) modules exist and
    cross-service tracing becomes important.
    """

    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        request_id = request.headers.get("X-Request-ID") or str(uuid.uuid4())
        request.request_id = request_id

        start_time = time.monotonic()
        response = self.get_response(request)
        duration_ms = (time.monotonic() - start_time) * 1000

        response["X-Request-ID"] = request_id

        logger.info(
            "%s %s -> %s (%.1fms) [%s]",
            request.method,
            request.get_full_path(),
            response.status_code,
            duration_ms,
            request_id,
        )
        return response
