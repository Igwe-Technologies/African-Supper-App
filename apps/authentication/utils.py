def get_client_ip(request) -> str | None:
    """Best-effort client IP extraction, honoring a trusted reverse
    proxy's X-Forwarded-For header (set by the load balancer in staging/
    prod - see /docs/deployment.md) before falling back to REMOTE_ADDR.
    """
    forwarded_for = request.META.get("HTTP_X_FORWARDED_FOR")
    if forwarded_for:
        return forwarded_for.split(",")[0].strip()
    return request.META.get("REMOTE_ADDR")
