import secrets

from django.core.management.base import BaseCommand
from django.db import transaction
from django.utils import timezone

from apps.authentication.models import Device, OTPCode
from apps.businesses.models import Business
from apps.calls.models import Call
from apps.contacts.models import Contact
from apps.groups.models import Group, GroupMessage, Membership
from apps.marketplace.models import Listing
from apps.messaging.models import ConversationClear, Message
from apps.moderation.models import Report
from apps.notifications.models import BirthdayPreference, Notification, Reminder
from apps.profiles.models import BlockedUser, DeletionRequest, Profile
from apps.social.models import Comment, CommunityActivity, ContentMedia, Follow, Like, Post, Repost
from apps.stories.models import Story, StoryReaction


class Command(BaseCommand):
    help = "Erase queued personal data. Retain anonymized account references for financial/order integrity."

    def handle(self, *args, **options):
        for ident in DeletionRequest.objects.filter(processed_at__isnull=True).values_list("pk", flat=True)[
            :100
        ]:
            with transaction.atomic():
                req = DeletionRequest.objects.select_for_update().get(pk=ident)
                if req.processed_at:
                    continue
                user = req.user
                # Remove own uploads, but retain files referenced by a forwarded message until its owner deletes it.
                profile = Profile.objects.filter(user=user).first()
                if profile and profile.avatar:
                    profile.avatar.delete(save=False)
                for msg in Message.objects.filter(sender=user):
                    msg.soft_delete()
                for model, field in [
                    (Profile, "user"),
                    (ConversationClear, "user"),
                    (Device, "user"),
                    (OTPCode, "user"),
                    (Post, "author"),
                    (Comment, "author"),
                    (Like, "user"),
                    (Repost, "user"),
                    (StoryReaction, "user"),
                    (Follow, "author"),
                    (Follow, "follower"),
                    (ContentMedia, "owner"),
                    (CommunityActivity, "user"),
                    (Story.selected_contacts.through, "user"),
                    (Story, "owner"),
                    (Business, "owner"),
                    (Group, "owner"),
                    (Membership, "user"),
                    (GroupMessage, "author"),
                    (Reminder, "user"),
                    (BirthdayPreference, "user"),
                    (Notification, "user"),
                ]:
                    model.objects.filter(**{field: user}).delete()
                Notification.objects.filter(kind="group_birthday", actor=user).delete()
                GroupMessage.objects.filter(birthday_for=user).update(birthday_for=None)
                Contact.objects.filter(owner=user).delete()
                Contact.objects.filter(contact_user=user).delete()
                BlockedUser.objects.filter(blocker=user).delete()
                BlockedUser.objects.filter(blocked=user).delete()
                Call.objects.filter(caller=user).delete()
                Call.objects.filter(recipient=user).delete()
                Report.objects.filter(reporter=user).update(reporter=None, reason="Reporter account deleted.")
                Listing.objects.filter(owner=user).update(
                    is_published=False, title="Unavailable", description=""
                )
                user.phone_number = "deleted-" + secrets.token_hex(6)
                user.email = None
                user.country = None
                user.phone_verified = False
                user.email_verified = False
                user.is_active = False
                user.is_staff = False
                user.is_superuser = False
                user.last_login_at = None
                user.set_unusable_password()
                user.save()
                user.groups.clear()
                user.user_permissions.clear()
                req.processed_at = timezone.now()
                req.save(update_fields=["processed_at"])
        self.stdout.write("Queued deletions processed")
