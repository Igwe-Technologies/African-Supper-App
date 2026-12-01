import uuid
from datetime import timedelta
from decimal import Decimal
from io import StringIO
from unittest.mock import patch

from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.core.management import call_command
from django.test import override_settings
from django.utils import timezone
from rest_framework.test import APITestCase

from apps.contacts.models import Contact
from apps.country_config.models import Country, CountryFeatureFlag, Currency
from apps.groups.models import Group, Membership
from apps.ledger.models import Transfer
from apps.ledger.services import transfer
from apps.marketplace.models import Listing
from apps.notifications.models import Notification, Reminder
from apps.profiles.models import BlockedUser, DeletionRequest
from apps.social.models import Post
from apps.stories.models import Story
from apps.wallet.models import Wallet

User = get_user_model()


class FeatureTests(APITestCase):
    def setUp(self):
        cache.clear()
        self.a = User.objects.create_user(
            phone_number="+23276000101", password="Correct-Horse-42!", phone_verified=True
        )
        self.b = User.objects.create_user(
            phone_number="+23276000102", password="Correct-Horse-42!", phone_verified=True
        )
        self.c = User.objects.create_user(
            phone_number="+23276000103", password="Correct-Horse-42!", phone_verified=True
        )
        self.client.force_authenticate(self.a)

    def post(self, path, data):
        return self.client.post("/api/v1/" + path, data, format="json")

    def test_anonymous_product_access_denied(self):
        self.client.force_authenticate(None)
        for path in [
            "social/posts",
            "stories",
            "businesses",
            "marketplace/listings",
            "orders",
            "groups",
            "notifications",
            "reminders",
            "moderation/reports",
            "calls",
            "wallets",
            "gifts",
        ]:
            with self.subTest(path=path):
                self.assertEqual(self.client.get("/api/v1/" + path + "/").status_code, 401)

    def test_post_defaults_private_and_cannot_be_read_or_edited_by_others(self):
        r = self.post("social/posts/", {"body": "Private draft"})
        self.assertEqual(r.status_code, 201, r.data)
        ident = r.data["id"]
        self.assertEqual(r.data["audience"], "private")
        self.client.force_authenticate(self.b)
        self.assertEqual(self.client.get(f"/api/v1/social/posts/{ident}/").status_code, 404)
        self.assertEqual(
            self.client.patch(f"/api/v1/social/posts/{ident}/", {"body": "overwrite"}).status_code, 404
        )

    def test_public_post_read_but_no_ownership_takeover(self):
        p = Post.objects.create(author=self.a, body="Public", audience="public")
        self.client.force_authenticate(self.b)
        self.assertEqual(self.client.get(f"/api/v1/social/posts/{p.id}/").status_code, 200)
        self.assertEqual(
            self.client.patch(f"/api/v1/social/posts/{p.id}/", {"body": "changed"}).status_code, 403
        )
        self.assertEqual(self.client.delete(f"/api/v1/social/posts/{p.id}/").status_code, 403)

    def test_contacts_post_requires_owner_address_book(self):
        p = Post.objects.create(author=self.a, body="Contacts", audience="contacts")
        self.client.force_authenticate(self.b)
        self.assertEqual(self.client.get(f"/api/v1/social/posts/{p.id}/").status_code, 404)
        Contact.objects.create(owner=self.a, contact_user=self.b)
        self.assertEqual(self.client.get(f"/api/v1/social/posts/{p.id}/").status_code, 200)
        BlockedUser.objects.create(blocker=self.b, blocked=self.a)
        self.assertEqual(self.client.get(f"/api/v1/social/posts/{p.id}/").status_code, 404)

    def test_likes_idempotent_and_comments_owner_control(self):
        p = Post.objects.create(author=self.a, body="Public", audience="public")
        self.client.force_authenticate(self.b)
        for _ in range(2):
            self.assertEqual(self.post(f"social/posts/{p.id}/like/", {}).data["count"], 1)
        c = self.post(f"social/posts/{p.id}/comments/", {"body": "Hi"})
        self.assertEqual(c.status_code, 201)
        self.client.force_authenticate(self.c)
        self.assertEqual(
            self.client.delete(f"/api/v1/social/posts/{p.id}/comments/{c.data['id']}/").status_code, 403
        )

    def test_stories_expire_and_default_to_contacts(self):
        r = self.post("stories/", {"body": "temporary"})
        self.assertEqual(r.status_code, 201, r.data)
        story = Story.objects.get(pk=r.data["id"])
        self.assertEqual(story.audience, "contacts")
        story.expires_at = timezone.now() - timedelta(seconds=1)
        story.save()
        self.assertEqual(self.client.get(f"/api/v1/stories/{story.id}/").status_code, 404)

    def test_business_verification_not_user_writable(self):
        r = self.post("businesses/", {"name": "Shop", "is_verified": True})
        self.assertEqual(r.status_code, 201, r.data)
        self.assertFalse(r.data["is_verified"])
        self.assertFalse(r.data["is_published"])

    def test_group_invitation_requires_acceptance(self):
        r = self.post("groups/", {"name": "Research"})
        self.assertEqual(r.status_code, 201, r.data)
        ident = r.data["id"]
        self.assertEqual(self.post(f"groups/{ident}/invite/", {"user_id": str(self.b.id)}).status_code, 201)
        self.client.force_authenticate(self.b)
        self.assertEqual(self.client.get(f"/api/v1/groups/{ident}/messages/").status_code, 404)
        self.assertEqual(self.post(f"groups/{ident}/accept/", {}).status_code, 200)
        self.assertEqual(self.post(f"groups/{ident}/messages/", {"body": "Hello"}).status_code, 201)
        self.client.force_authenticate(self.c)
        self.assertEqual(self.post(f"groups/{ident}/accept/", {}).status_code, 404)

    def test_group_member_cannot_invite_or_rename(self):
        g = Group.objects.create(owner=self.a, name="Private")
        Membership.objects.create(group=g, user=self.b, accepted=True)
        self.client.force_authenticate(self.b)
        self.assertEqual(self.post(f"groups/{g.id}/invite/", {"user_id": str(self.c.id)}).status_code, 403)
        self.assertEqual(self.client.patch(f"/api/v1/groups/{g.id}/", {"name": "Hacked"}).status_code, 403)

    def test_removed_member_loses_history_access(self):
        g = Group.objects.create(owner=self.a, name="Private")
        Membership.objects.create(group=g, user=self.a, accepted=True)
        Membership.objects.create(group=g, user=self.b, accepted=True)
        self.assertEqual(self.client.delete(f"/api/v1/groups/{g.id}/members/{self.b.id}/").status_code, 204)
        self.client.force_authenticate(self.b)
        self.assertEqual(self.client.get(f"/api/v1/groups/{g.id}/messages/").status_code, 404)

    def test_reminders_delivered_once_and_inbox_private(self):
        Reminder.objects.create(
            user=self.a, title="Private task", due_at=timezone.now() - timedelta(seconds=1)
        )
        for _ in range(2):
            call_command("deliver_reminders", stdout=StringIO())
        self.assertEqual(Notification.objects.filter(user=self.a).count(), 1)
        self.client.force_authenticate(self.b)
        self.assertEqual(self.client.get("/api/v1/notifications/").data["count"], 0)

    def test_reminder_invalid_past_date(self):
        r = self.post(
            "reminders/", {"title": "old", "due_at": (timezone.now() - timedelta(days=1)).isoformat()}
        )
        self.assertEqual(r.status_code, 400)

    def test_reporting_does_not_expose_other_reports(self):
        p = Post.objects.create(author=self.b, body="Public", audience="public")
        r = self.post(
            "moderation/reports/", {"target_type": "post", "target_id": str(p.id), "reason": "abuse"}
        )
        self.assertEqual(r.status_code, 201, r.data)
        self.client.force_authenticate(self.b)
        self.assertEqual(self.client.get("/api/v1/moderation/reports/").data["count"], 0)

    def test_admin_and_analytics_deny_regular_users(self):
        self.assertEqual(self.client.get("/api/v1/administration/moderation/").status_code, 403)
        self.assertEqual(self.client.get("/api/v1/analytics/overview/").status_code, 403)

    def test_call_requires_privacy_consent_and_recipient_acceptance(self):
        data = {"recipient": str(self.b.id), "kind": "audio"}
        self.assertEqual(self.post("calls/", data).status_code, 403)
        Contact.objects.create(owner=self.b, contact_user=self.a)
        r = self.post("calls/", data)
        self.assertEqual(r.status_code, 201, r.data)
        path = f"calls/{r.data['id']}/transition/"
        self.assertEqual(self.post(path, {"status": "accepted"}).status_code, 403)
        self.client.force_authenticate(self.b)
        self.assertEqual(self.post(path, {"status": "accepted"}).status_code, 200)
        self.assertEqual(self.post(path, {"status": "ended"}).status_code, 200)

    def test_discovery_requires_both_sides_consent(self):
        d = {"phone_numbers": [self.b.phone_number], "consent": True}
        self.assertEqual(self.post("contacts/discover/", dict(d, consent=False)).status_code, 400)
        self.assertEqual(self.post("contacts/discover/", d).data["matches"], [])
        p = self.b.profile
        p.discoverable_by_phone = True
        p.save()
        self.assertEqual(len(self.post("contacts/discover/", d).data["matches"]), 1)
        self.assertEqual(Contact.objects.count(), 0)
        BlockedUser.objects.create(blocker=self.b, blocked=self.a)
        self.assertEqual(self.post("contacts/discover/", d).data["matches"], [])

    def test_generated_username_does_not_publish_phone(self):
        self.assertNotIn(self.a.phone_number[-8:], self.a.profile.username)

    def test_export_excludes_other_people_and_secrets(self):
        Post.objects.create(author=self.a, body="mine")
        Post.objects.create(author=self.b, body="theirs")
        r = self.client.get("/api/v1/privacy/export/?resource=posts")
        self.assertEqual(len(r.data["results"]), 1)
        self.assertEqual(r.data["results"][0]["body"], "mine")
        self.assertNotIn("password", self.client.get("/api/v1/privacy/export/").data)

    def test_verified_deletion_removes_personal_data(self):
        Post.objects.create(author=self.a, body="erase me")
        with patch("apps.profiles.data_rights.verify_otp"):
            self.assertEqual(self.post("privacy/deletion/", {"code": "123456"}).status_code, 202)
        call_command("process_deletions", stdout=StringIO())
        self.a.refresh_from_db()
        self.assertFalse(self.a.is_active)
        self.assertIsNone(self.a.email)
        self.assertTrue(self.a.phone_number.startswith("deleted-"))
        self.assertFalse(Post.objects.filter(author=self.a).exists())
        self.assertIsNotNone(DeletionRequest.objects.get(user=self.a).processed_at)

    def test_payments_fail_closed(self):
        self.assertEqual(self.post("payments/availability/", {}).status_code, 503)
        self.assertFalse(self.client.get("/api/v1/payments/availability/").data["available"])

    def test_gifts_fail_closed_until_confirmed_split_is_implemented(self):
        from apps.gifts.models import Gift

        currency = Currency.objects.create(code="SLE", name="Leone", symbol="Le")
        gift = Gift.objects.create(name="Thanks", price=Decimal("10"), currency=currency, is_active=True)
        response = self.post(
            f"gifts/{gift.id}/send/", {"recipient": str(self.b.id), "idempotency_key": str(uuid.uuid4())}
        )
        self.assertEqual(response.status_code, 503)
        self.assertEqual(Transfer.objects.count(), 0)


class OrderTests(APITestCase):
    post = FeatureTests.post

    def setUp(self):
        FeatureTests.setUp(self)
        self.currency = Currency.objects.create(code="SLE", name="Leone", symbol="Le")
        self.listing = Listing.objects.create(
            owner=self.b,
            title="Rice",
            description="Bag",
            price=Decimal("10"),
            currency=self.currency,
            stock=5,
            is_published=True,
        )

    def order(self, key=None, quantity=2):
        return self.post(
            "orders/",
            {
                "listing": str(self.listing.id),
                "quantity": quantity,
                "idempotency_key": str(key or uuid.uuid4()),
            },
        )

    def test_order_reserves_stock_once_and_uses_server_price(self):
        key = uuid.uuid4()
        first = self.order(key)
        second = self.order(key)
        self.assertEqual(first.status_code, 201, first.data)
        self.assertEqual(second.status_code, 200, second.data)
        self.assertEqual(first.data["id"], second.data["id"])
        self.assertEqual(Decimal(first.data["total"]), 20)
        self.listing.refresh_from_db()
        self.assertEqual(self.listing.stock, 3)
        self.assertEqual(self.order(key, 3).status_code, 400)

    def test_order_insufficient_stock(self):
        self.assertEqual(self.order(quantity=6).status_code, 400)

    def test_order_cancellation_restocks_once(self):
        r = self.order()
        path = f"orders/{r.data['id']}/transition/"
        self.assertEqual(self.post(path, {"status": "cancelled"}).status_code, 200)
        self.assertEqual(self.post(path, {"status": "cancelled"}).status_code, 400)
        self.listing.refresh_from_db()
        self.assertEqual(self.listing.stock, 5)

    def test_buyer_cannot_accept_and_stranger_cannot_read(self):
        r = self.order()
        ident = r.data["id"]
        self.assertEqual(self.post(f"orders/{ident}/transition/", {"status": "accepted"}).status_code, 403)
        self.client.force_authenticate(self.c)
        self.assertEqual(self.client.get(f"/api/v1/orders/{ident}/").status_code, 404)


class WalletTests(APITestCase):
    def setUp(self):
        cache.clear()
        currency = Currency.objects.create(code="SLE", name="Leone", symbol="Le")
        country = Country.objects.create(
            iso_code="SL",
            name="Sierra Leone",
            phone_code="+232",
            default_currency=currency,
            is_active=True,
            max_daily_transaction_limit=100,
        )
        CountryFeatureFlag.objects.create(country=country, feature_key="wallet", is_enabled=True)
        self.a = User.objects.create_user(phone_number="+23276000901", country=country)
        self.b = User.objects.create_user(phone_number="+23276000902", country=country)
        self.sender = Wallet.objects.create(user=self.a, currency=currency, is_verified=True, balance=50)
        self.recipient = Wallet.objects.create(user=self.b, currency=currency, is_verified=True)

    def send(self, amount="10", key=None):
        return transfer(
            user=self.a,
            sender_id=self.sender.id,
            recipient_id=self.recipient.id,
            amount=amount,
            idempotency_key=key or uuid.uuid4(),
        )

    def test_transfers_disabled_by_default(self):
        from rest_framework.exceptions import PermissionDenied

        with self.assertRaises(PermissionDenied):
            self.send()

    @override_settings(WALLET_TRANSFERS_ENABLED=True)
    def test_balanced_transfer_and_idempotency(self):
        key = uuid.uuid4()
        first = self.send(key=key)
        second = self.send(key=key)
        self.assertEqual(first.id, second.id)
        self.sender.refresh_from_db()
        self.recipient.refresh_from_db()
        self.assertEqual(self.sender.balance, 40)
        self.assertEqual(self.recipient.balance, 10)
        self.assertEqual(Transfer.objects.count(), 1)

    @override_settings(WALLET_TRANSFERS_ENABLED=True)
    def test_invalid_or_insufficient_amount_rolls_back(self):
        from rest_framework.exceptions import ValidationError

        for amount in ["-1", "0", "0.001", "51", "NaN"]:
            with self.subTest(amount=amount), self.assertRaises(ValidationError):
                self.send(amount)
        self.sender.refresh_from_db()
        self.assertEqual(self.sender.balance, 50)
        self.assertEqual(Transfer.objects.count(), 0)

    @override_settings(WALLET_TRANSFERS_ENABLED=True)
    def test_unverified_wallet_rejected(self):
        from rest_framework.exceptions import PermissionDenied

        self.recipient.is_verified = False
        self.recipient.save()
        with self.assertRaises(PermissionDenied):
            self.send()

    @override_settings(WALLET_TRANSFERS_ENABLED=True)
    def test_other_users_wallet_rejected(self):
        from rest_framework.exceptions import PermissionDenied

        with self.assertRaises(PermissionDenied):
            transfer(
                user=self.b,
                sender_id=self.sender.id,
                recipient_id=self.recipient.id,
                amount=10,
                idempotency_key=uuid.uuid4(),
            )
