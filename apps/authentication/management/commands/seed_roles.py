"""Seed baseline Django Groups for the platform's staff roles.

Per /docs/user-roles.md, roles are enforced via Django Group/Permission
plus DRF permission classes. This command creates the *group* records
(Moderator, Finance/Compliance Officer, Platform Administrator) so they
exist to be assigned to staff users via the Django admin or a future
admin-dashboard endpoint. Fine-grained custom permissions (e.g.
`moderation.can_suspend_user`) are added as those apps gain real models
in later sprints - this command is safe to re-run (idempotent) and will
pick up newly-defined permissions as they're added.

"Registered User" and "Business Account" are NOT Django Groups - they
are plain authenticated users distinguished by the `is_business_account`
flag on the User model (see user-roles.md), so they are intentionally
not created here.
"""

from django.contrib.auth.models import Group, Permission
from django.core.management.base import BaseCommand

ROLE_GROUPS = [
    "Moderator",
    "Finance Officer",
    "Platform Administrator",
]


class Command(BaseCommand):
    help = "Seed baseline staff role groups (Moderator, Finance Officer, Platform Administrator)."

    def handle(self, *args, **options):
        created_count = 0
        for name in ROLE_GROUPS:
            _group, created = Group.objects.get_or_create(name=name)
            grants = {
                "Moderator": [
                    ("moderation", "view_report"),
                    ("moderation", "change_report"),
                    ("social", "change_post"),
                    ("marketplace", "change_listing"),
                ],
                "Finance Officer": [
                    ("wallet", "view_wallet"),
                    ("ledger", "view_transfer"),
                    ("payments", "view_paymentintent"),
                ],
                "Platform Administrator": [
                    ("administration", "view_auditevent"),
                    ("businesses", "view_business"),
                ],
            }
            for app, code in grants[name]:
                permission = Permission.objects.filter(content_type__app_label=app, codename=code).first()
                if permission:
                    _group.permissions.add(permission)
            if created:
                created_count += 1
                self.stdout.write(self.style.SUCCESS(f"Created group: {name}"))
            else:
                self.stdout.write(f"Group already exists: {name}")

        self.stdout.write(self.style.SUCCESS(f"Done. {created_count} group(s) created."))
