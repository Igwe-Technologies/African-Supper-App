"""Authenticate WebSocket handshakes with the existing revocable sessions.

Native clients send an Authorization header. Browsers and older builds retain
the query token fallback until their connection protocol can be upgraded.
"""

from __future__ import annotations

from urllib.parse import parse_qs

from channels.db import database_sync_to_async
from channels.middleware import BaseMiddleware
from django.contrib.auth.models import AnonymousUser


@database_sync_to_async
def _get_user_from_token(token: str):
    from apps.authentication.backends import SessionJWTAuthentication

    try:
        auth = SessionJWTAuthentication()
        return auth.get_user(auth.get_validated_token(token))
    except Exception:
        return AnonymousUser()


class JWTAuthMiddleware(BaseMiddleware):
    async def __call__(self, scope, receive, send):
        header = dict(scope.get("headers", ())).get(b"authorization")
        if header is not None:
            parts = header.decode("ascii", errors="replace").split()
            token = parts[1] if len(parts) == 2 and parts[0].lower() == "bearer" else None
        else:
            query_string = scope.get("query_string", b"").decode("ascii", errors="replace")
            token = parse_qs(query_string).get("token", [None])[0]
        scope["access_token"] = token
        scope["user"] = await _get_user_from_token(token) if token else AnonymousUser()
        return await super().__call__(scope, receive, send)
