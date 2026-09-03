"""ASGI config for config project.

Sprint 4: extended from the default Django ASGI app to a
`ProtocolTypeRouter` so the same ASGI server (daphne, via `manage.py
runserver` with Channels installed) serves both plain HTTP (the
existing DRF API, unchanged) and WebSocket connections for real-time
messaging (`ws/messaging/`), routed through `JWTAuthMiddleware` so
`scope["user"]` is populated the same way `request.user` is on the
REST side.
"""

import os

from django.core.asgi import get_asgi_application

os.environ.setdefault("DJANGO_SETTINGS_MODULE", "config.settings.dev")

# get_asgi_application() must be called before importing anything that
# touches models/apps (e.g. routing -> consumers -> models), otherwise
# Django raises AppRegistryNotReady.
django_asgi_app = get_asgi_application()

from channels.routing import ProtocolTypeRouter, URLRouter  # noqa: E402

from apps.messaging.middleware import JWTAuthMiddleware  # noqa: E402
from apps.messaging.routing import websocket_urlpatterns  # noqa: E402

application = ProtocolTypeRouter(
    {
        "http": django_asgi_app,
        "websocket": JWTAuthMiddleware(URLRouter(websocket_urlpatterns)),
    }
)
