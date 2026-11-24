"""WebSocket URL routing for apps.messaging."""

from django.urls import re_path

from apps.notifications.consumers import InboxConsumer

from .consumers import MessagingConsumer

websocket_urlpatterns = [
    re_path(r"^ws/notifications/$", InboxConsumer.as_asgi()),
    re_path(r"^ws/messaging/$", MessagingConsumer.as_asgi()),
]
