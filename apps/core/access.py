"""Shared visibility predicates. Blocks are applied before audiences."""

from django.db.models import Q

from apps.contacts.models import Contact
from apps.profiles.models import BlockedUser


def blocked_ids(user):
    return set(BlockedUser.objects.filter(blocker=user).values_list("blocked_id", flat=True)) | set(
        BlockedUser.objects.filter(blocked=user).values_list("blocker_id", flat=True)
    )


def visible_content(qs, user, owner="author", additional=None):
    contacts = Contact.objects.filter(contact_user=user, is_blocked=False).values_list("owner_id", flat=True)
    audience = (
        Q(**{owner: user}) | Q(audience="public") | Q(audience="contacts", **{owner + "__in": contacts})
    )
    if additional is not None:
        audience |= additional
    return qs.exclude(**{owner + "__in": blocked_ids(user)}).filter(audience)
