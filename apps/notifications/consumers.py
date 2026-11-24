import asyncio
import time

from channels.generic.websocket import AsyncJsonWebsocketConsumer
from redis.exceptions import RedisError
from rest_framework_simplejwt.tokens import AccessToken

from apps.messaging.middleware import _get_user_from_token

from .realtime import inbox_group


class InboxConsumer(AsyncJsonWebsocketConsumer):
    subscription = None
    expiration = None

    async def connect(self):
        user = self.scope["user"]
        if not user.is_authenticated:
            await self.close(code=4401)
            return
        try:
            deadline = AccessToken(self.scope["access_token"])["exp"]
        except Exception:
            await self.close(code=4401)
            return
        self.subscription = inbox_group(user.pk)
        try:
            await asyncio.wait_for(self.channel_layer.group_add(self.subscription, self.channel_name), 4)
        except (TimeoutError, OSError, RedisError):
            self.subscription = None
            await self.close(code=1013)
            return
        await self.accept()
        self.expiration = asyncio.create_task(self.close_when_expired(deadline))

    async def close_when_expired(self, deadline):
        await asyncio.sleep(max(0, deadline - time.time()))
        await self.close(code=4401)

    async def disconnect(self, close_code):
        if self.expiration:
            self.expiration.cancel()
        if self.subscription:
            try:
                await asyncio.wait_for(
                    self.channel_layer.group_discard(self.subscription, self.channel_name), 4
                )
            except (TimeoutError, OSError, RedisError):
                pass

    async def inbox_changed(self, event):
        user = await _get_user_from_token(self.scope["access_token"])
        if not user.is_authenticated:
            await self.close(code=4401)
            return
        await self.send_json({"type": "inbox.changed"})
