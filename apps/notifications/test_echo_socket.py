from channels.db import database_sync_to_async
from channels.layers import get_channel_layer
from channels.testing import WebsocketCommunicator
from django.contrib.auth import get_user_model
from django.test import TransactionTestCase

from apps.authentication.services import issue_tokens_for_device
from apps.social.models import Post
from apps.social.realtime import post_group
from config.asgi import application


class EchoSocketTests(TransactionTestCase):
    def setUp(self):
        users = get_user_model()
        self.author = users.objects.create_user(email="socket-owner@example.test")
        self.viewer = users.objects.create_user(email="socket-audience@example.test")
        self.echo = Post.objects.create(author=self.author, body="Socket test", audience="private")

    @database_sync_to_async
    def access(self):
        return issue_tokens_for_device(user=self.viewer, device_id="socket-fixture", platform="web")[0]

    @database_sync_to_async
    def set_visibility(self, visibility):
        Post.objects.filter(pk=self.echo.pk).update(audience=visibility)

    async def test_native_bearer_and_malformed_header(self):
        token = await self.access()
        native = WebsocketCommunicator(
            application, "/ws/notifications/", headers=[(b"authorization", f"Bearer {token}".encode())]
        )
        self.assertTrue((await native.connect())[0])
        await native.disconnect()
        malformed = WebsocketCommunicator(
            application, f"/ws/notifications/?token={token}", headers=[(b"authorization", b"Basic unknown")]
        )
        self.assertFalse((await malformed.connect())[0])

    async def test_watch_and_notifications_respect_current_audience(self):
        token = await self.access()
        socket = WebsocketCommunicator(application, f"/ws/notifications/?token={token}")
        self.assertTrue((await socket.connect())[0])
        post_id = str(self.echo.pk)
        event = {"type": "echo.changed", "id": post_id}
        try:

            async def subscribe():
                await socket.send_json_to({"type": "echo.watch", "ids": [post_id]})
                self.assertEqual(await socket.receive_json_from(), {"type": "echo.watching"})

            await subscribe()
            await get_channel_layer().group_send(post_group(post_id), event)
            self.assertTrue(await socket.receive_nothing(timeout=0.1))

            await self.set_visibility("public")
            await subscribe()
            await get_channel_layer().group_send(post_group(post_id), event)
            self.assertEqual(await socket.receive_json_from(), event)

            await self.set_visibility("private")
            await get_channel_layer().group_send(post_group(post_id), event)
            self.assertTrue(await socket.receive_nothing(timeout=0.1))
        finally:
            await socket.disconnect()
