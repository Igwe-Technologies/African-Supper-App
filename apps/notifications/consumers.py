import asyncio
import time
from uuid import UUID

from channels.db import database_sync_to_async
from channels.generic.websocket import AsyncJsonWebsocketConsumer
from redis.exceptions import RedisError
from rest_framework_simplejwt.tokens import AccessToken

from apps.messaging.middleware import _get_user_from_token
from apps.social.realtime import post_group
from apps.social.visibility import visible_posts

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
        self.echoes = set()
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
                await self.set_echoes(set())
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

    @database_sync_to_async
    def visible_echoes(self, user, ids):
        return set(visible_posts(user).filter(pk__in=ids).values_list("pk", flat=True))

    async def set_echoes(self, ids):
        leaving = [
            self.channel_layer.group_discard(post_group(pk), self.channel_name) for pk in self.echoes - ids
        ]
        joining = [
            self.channel_layer.group_add(post_group(pk), self.channel_name) for pk in ids - self.echoes
        ]
        if leaving or joining:
            await asyncio.wait_for(asyncio.gather(*leaving, *joining), timeout=4)
        self.echoes = ids

    async def receive_json(self, content, **kwargs):
        if not isinstance(content, dict) or content.get("type") != "echo.watch":
            return
        raw = content.get("ids")
        if not isinstance(raw, list) or len(raw) > 30:
            return
        try:
            ids = {UUID(value) for value in raw if isinstance(value, str)}
        except ValueError:
            return
        user = await _get_user_from_token(self.scope["access_token"])
        if not user.is_authenticated:
            await self.close(code=4401)
            return
        try:
            await self.set_echoes(await self.visible_echoes(user, ids))
            await self.send_json({"type": "echo.watching"})
        except (TimeoutError, OSError, RedisError):
            await self.close(code=1013)

    async def echo_changed(self, event):
        ident = UUID(event["id"])
        if ident not in self.echoes:
            return
        user = await _get_user_from_token(self.scope["access_token"])
        if user.is_authenticated and await self.visible_echoes(user, [ident]):
            await self.send_json({"type": "echo.changed", "id": str(ident)})
