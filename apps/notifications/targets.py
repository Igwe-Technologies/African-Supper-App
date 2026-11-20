"""Resolve private reminder links against current access; never copy message bodies."""

from django.db.models import Q

from apps.core.access import blocked_ids
from apps.groups.models import Group, GroupMessage, Membership
from apps.marketplace.models import Listing
from apps.messaging.history import visible_messages
from apps.messaging.models import Conversation, ConversationClear, Message


def resolve_target(user, kind, ident):
    if not kind or not ident:
        return None
    blocked = blocked_ids(user)
    if kind in ("chat", "message"):
        chats = Conversation.objects.filter(Q(user_a=user) | Q(user_b=user)).exclude(
            Q(user_a_id__in=blocked) | Q(user_b_id__in=blocked)
        )
        if kind == "message":
            message = visible_messages(
                Message.objects.filter(pk=ident, conversation__in=chats, is_deleted=False), user.id
            ).first()
            if not message:
                return None
            ident = message.conversation_id
        chat = chats.filter(pk=ident).first()
        if chat and (
            not ConversationClear.objects.filter(conversation=chat, user=user).exists()
            or visible_messages(chat.messages.all(), user.id).exists()
        ):
            return {"type": "chat", "id": str(chat.id), "title": "Conversation"}
    elif kind in ("group", "group_message"):
        from apps.profiles.family import family_allows

        if not family_allows(user.id, "groups_allowed"):
            return None
        groups = Group.objects.filter(
            pk__in=Membership.objects.filter(user=user, accepted=True).values("group_id")
        )
        if kind == "group_message":
            message = (
                GroupMessage.objects.filter(pk=ident, group__in=groups).exclude(author_id__in=blocked).first()
            )
            if not message:
                return None
            ident = message.group_id
        group = groups.filter(pk=ident).first()
        if group:
            return {"type": "group", "id": str(group.id), "title": group.name}
    elif kind == "listing":
        listing = (
            Listing.objects.filter(pk=ident, is_hidden=False)
            .filter(Q(owner=user) | Q(is_published=True))
            .exclude(owner_id__in=blocked)
            .first()
        )
        if listing:
            return {"type": "listing", "id": str(listing.id), "title": listing.title}
    return None
