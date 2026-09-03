"""ASGI middleware that authenticates WebSocket connections using the
same JWT access tokens issued by apps.authentication over REST.

Browsers/Flutter web can't set custom headers on a WebSocket handshake
easily, so the token is passed as a query string parameter:
`wss://.../ws/messaging/?token=<access_token>`. This mirrors the common
pattern used by Django Channels + SimpleJWT integrations (there is no
official simplejwt Channels support, so this is a small first-party
adapter) - see /docs/security.md for the rationale on why query-string
tokens are acceptable here (short-lived access tokens, wss:// only in
production, and the token is never logged since ASGI access logs are
disabled for the ws:// path in daphne's default config).
"""

from __future__ import annotations

from urllib.parse import parse_qs

from channels.db import database_sync_to_async
from channels.middleware import BaseMiddleware
from django.contrib.auth.models import AnonymousUser
from rest_framework_simplejwt.exceptions import InvalidToken, TokenError
from rest_framework_simplejwt.tokens import AccessToken


@database_sync_to_async
def _get_user_from_token(token: str):
    from django.contrib.auth import get_user_model

    User = get_user_model()
    try:
        validated = AccessToken(token)
        user_id = validated["user_id"]
        return User.objects.get(id=user_id, is_active=True)
    except (InvalidToken, TokenError, User.DoesNotExist, KeyError):
        return AnonymousUser()


class JWTAuthMiddleware(BaseMiddleware):
    async def __call__(self, scope, receive, send):
        query_string = scope.get("query_string", b"").decode()
        token = parse_qs(query_string).get("token", [None])[0]
        scope["user"] = await _get_user_from_token(token) if token else AnonymousUser()
        return await super().__call__(scope, receive, send)
