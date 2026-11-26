from django.contrib.auth import get_user_model
from django.core.management.base import BaseCommand

from apps.groups.models import Membership
from apps.notifications.birthdays import deliver_for, today_birthdays


class Command(BaseCommand):
    help = "Deliver opted-in birthday notices. Run during the day in Freetown time."

    def handle(self, *args, **options):
        birthdays = today_birthdays()
        groups = Membership.objects.filter(
            accepted=True, user_id__in=birthdays.filter(share_in_groups=True).values("user_id")
        ).values("group_id")
        members = Membership.objects.filter(accepted=True, muted=False, group_id__in=groups)
        users = get_user_model().objects.filter(is_active=True)
        recipients = users.filter(pk__in=birthdays.filter(remind_me=True).values("user_id")) | users.filter(
            pk__in=members.values("user_id")
        )
        count = sum(deliver_for(user) for user in recipients.iterator(chunk_size=100))
        self.stdout.write(f"Delivered {count} birthday notifications")
