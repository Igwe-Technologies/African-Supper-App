"""Opt-in calendar celebrations in the private notification inbox."""

from calendar import isleap
from datetime import date
from uuid import NAMESPACE_URL, uuid5

from django.db import transaction
from django.db.models import Exists, OuterRef, Q, Subquery
from django.utils import timezone
from rest_framework import serializers
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.core.access import blocked_ids
from apps.groups.models import Membership
from apps.profiles.family import family_allows

from .models import BirthdayPreference, Notification
from .realtime import invalidate_inbox

GROUP_BIRTHDAY = "group_birthday"
BIRTHDAY = "birthday"
TEMPLATES = {
    "warm": {
        "en": "Happy birthday, @{name}! Wishing you a beautiful year ahead.",
        "fr": "Joyeux anniversaire, @{name} ! Je te souhaite une très belle année.",
    },
    "cheers": {
        "en": "Happy birthday, @{name}! Here's to more joy and good memories.",
        "fr": "Joyeux anniversaire, @{name} ! Plein de joie et de beaux souvenirs à venir.",
    },
    "together": {
        "en": "Let's celebrate @{name} today. Happy birthday!",
        "fr": "Fêtons @{name} aujourd’hui. Joyeux anniversaire !",
    },
}


def today():
    # Freetown is UTC year-round. Group members see the same celebration day.
    return timezone.now().date()


def today_birthdays():
    day = today()
    dates = Q(month=day.month, day=day.day)
    if day.month == 2 and day.day == 28 and not isleap(day.year):
        dates |= Q(month=2, day=29)
    return BirthdayPreference.objects.filter(dates, user__is_active=True)


def group_birthdays(group, viewer, blocked=None):
    if blocked is None:
        blocked = blocked_ids(viewer)
    members = group.memberships.filter(accepted=True).exclude(user_id__in=blocked)
    return today_birthdays().filter(share_in_groups=True, user_id__in=members.values("user_id"))


def eligible_notifications(items, viewer):
    """Previously delivered group birthday notices respect current access."""
    other = ~Q(kind=GROUP_BIRTHDAY)
    if not family_allows(viewer.pk, "groups_allowed"):
        return items.filter(other)
    memberships = Membership.objects.filter(group_id=OuterRef("target_id"), accepted=True, user=viewer)
    birthday_members = Membership.objects.filter(
        group_id=OuterRef("target_id"), user_id=OuterRef("actor_id"), accepted=True
    )
    return items.filter(
        other
        | (
            Q(actor__is_active=True, actor__birthdaypreference__share_in_groups=True)
            & ~Q(actor_id__in=blocked_ids(viewer))
            & Exists(memberships)
            & Exists(birthday_members)
        )
    )


def deliver_for(viewer):
    if not viewer.is_active:
        return 0
    year = today().year
    notices = []
    if today_birthdays().filter(user=viewer, remind_me=True).exists():
        notices.append(
            Notification(
                id=uuid5(NAMESPACE_URL, f"echo/birthday/{viewer.pk}/{year}"),
                user=viewer,
                kind=BIRTHDAY,
                text="Happy birthday from Echo!",
            )
        )
    if family_allows(viewer.pk, "groups_allowed"):
        groups = Membership.objects.filter(user=viewer, accepted=True, muted=False)
        birthday_users = (
            today_birthdays()
            .filter(share_in_groups=True)
            .exclude(user_id__in=blocked_ids(viewer) | {viewer.pk})
        )
        people = Membership.objects.filter(
            group_id__in=Subquery(groups.values("group_id")),
            user_id__in=Subquery(birthday_users.values("user_id")),
            accepted=True,
        ).values_list("group_id", "user_id")
        for group_id, actor_id in people:
            notices.append(
                Notification(
                    id=uuid5(NAMESPACE_URL, f"echo/birthday/{viewer.pk}/{group_id}/{actor_id}/{year}"),
                    user=viewer,
                    actor_id=actor_id,
                    kind=GROUP_BIRTHDAY,
                    text="A group member is celebrating a birthday today.",
                    target_type="group",
                    target_id=group_id,
                )
            )
    if not notices:
        return 0
    existing = set(Notification.objects.filter(pk__in=[n.pk for n in notices]).values_list("pk", flat=True))
    new = [n for n in notices if n.pk not in existing]
    if new:
        Notification.objects.bulk_create(new, ignore_conflicts=True)
        invalidate_inbox(viewer.pk)
    return len(new)


class BirthdayPreferenceSerializer(serializers.Serializer):
    month = serializers.IntegerField(min_value=1, max_value=12)
    day = serializers.IntegerField(min_value=1, max_value=31)
    remind_me = serializers.BooleanField(default=True)
    share_in_groups = serializers.BooleanField(default=False)

    def validate(self, data):
        try:
            date(2000, data["month"], data["day"])
        except ValueError:
            raise serializers.ValidationError({"day": "Choose a valid day for this month."}) from None
        return data


class BirthdayPreferenceView(APIView):
    def get(self, request):
        item = BirthdayPreference.objects.filter(user=request.user).first()
        return Response(BirthdayPreferenceSerializer(item).data if item else {})

    @transaction.atomic
    def put(self, request):
        serializer = BirthdayPreferenceSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        item, _ = BirthdayPreference.objects.update_or_create(
            user=request.user, defaults=serializer.validated_data
        )
        return Response(BirthdayPreferenceSerializer(item).data)

    @transaction.atomic
    def delete(self, request):
        BirthdayPreference.objects.filter(user=request.user).delete()
        return Response(status=204)
