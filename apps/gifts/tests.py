from datetime import date
from decimal import Decimal
from unittest.mock import patch
from uuid import uuid4

from django.contrib.auth import get_user_model
from django.test import override_settings
from rest_framework.test import APITestCase

from apps.country_config.models import Country, CountryFeatureFlag, Currency
from apps.groups.models import Group, Membership
from apps.ledger.models import Transfer
from apps.notifications.models import BirthdayPreference, Notification
from apps.wallet.models import Wallet

from .models import Gift, GiftReceipt


class BirthdayGiftsTests(APITestCase):
    def setUp(self):
        clock = patch("apps.notifications.birthdays.today", return_value=date(2027, 6, 12))
        clock.start()
        self.addCleanup(clock.stop)
        currency = Currency.objects.create(code="SLE", name="Leone", symbol="Le")
        market = Country.objects.create(
            iso_code="SL",
            name="Sierra Leone",
            phone_code="+232",
            default_currency=currency,
            is_active=True,
            max_daily_transaction_limit=Decimal("100"),
        )
        CountryFeatureFlag.objects.create(country=market, feature_key="wallet", is_enabled=True)
        self.wallets = [
            Wallet.objects.create(
                currency=currency,
                is_verified=True,
                user=get_user_model().objects.create_user(email=f"gift-{index}@example.test", country=market),
                balance=Decimal("15.00") if index == 0 else Decimal("0"),
            )
            for index in range(4)
        ]
        sender, receiver, platform, pool = self.wallets
        settings = override_settings(
            WALLET_TRANSFERS_ENABLED=True,
            BIRTHDAY_GIFTS_ENABLED=True,
            BIRTHDAY_GIFT_PLATFORM_WALLET_ID=str(platform.pk),
            BIRTHDAY_GIFT_CREATOR_POOL_WALLET_ID=str(pool.pk),
        )
        settings.enable()
        self.addCleanup(settings.disable)
        group = Group.objects.create(name="Birthday group", owner=sender.user)
        for person in [sender.user, receiver.user]:
            Membership.objects.create(group=group, user=person, accepted=True)
        BirthdayPreference.objects.create(user=receiver.user, month=6, day=12, share_in_groups=True)
        self.gift = Gift.objects.create(
            name="Birthday cake", coin_cost=50, price=Decimal("10.00"), currency=currency, is_active=True
        )
        Gift.objects.create(
            name="Birthday card", coin_cost=10, price=Decimal("2.00"), currency=currency, is_active=True
        )
        self.path = f"/api/v1/groups/{group.pk}/birthday-gifts/"
        self.body = {
            "gift_id": str(self.gift.pk),
            "recipient": str(receiver.user_id),
            "expected_coins": 50,
            "expected_price": "10.00",
            "client_id": str(uuid4()),
        }
        self.client.force_authenticate(sender.user)

    def test_cash_split_receipt_and_replay(self):
        catalogue = self.client.get(self.path).data["results"]
        self.assertEqual([item["coin_cost"] for item in catalogue], [10, 50])
        first = self.client.post(self.path, self.body, format="json")
        self.assertEqual(first.status_code, 201, first.data)
        repeated = self.client.post(self.path, self.body, format="json")
        self.assertEqual(repeated.status_code, 200, repeated.data)
        self.assertEqual(first.data["id"], repeated.data["id"])
        for wallet in self.wallets:
            wallet.refresh_from_db()
        self.assertEqual([wallet.balance for wallet in self.wallets], [5, 7, 2, 1])
        self.assertEqual(Transfer.objects.count(), 3)
        self.assertEqual(Notification.objects.filter(kind="birthday_gift").count(), 1)

    def test_partial_credit_and_outdated_price_leave_no_transfers(self):
        response = self.client.post(self.path, {**self.body, "expected_price": "5.00"}, format="json")
        self.assertEqual(response.status_code, 400)
        pool = self.wallets[-1]
        pool.is_frozen = True
        pool.save()
        response = self.client.post(self.path, self.body, format="json")
        self.assertEqual(response.status_code, 403, response.data)
        self.assertFalse(Transfer.objects.exists())
        self.assertFalse(GiftReceipt.objects.exists())
        for wallet in self.wallets:
            wallet.refresh_from_db()
        self.assertEqual([wallet.balance for wallet in self.wallets], [15, 0, 0, 0])

    @override_settings(BIRTHDAY_GIFTS_ENABLED=False)
    def test_live_configuration_must_enable_settlement(self):
        self.assertEqual(self.client.get(self.path).data["results"], [])
        self.assertEqual(self.client.post(self.path, self.body, format="json").status_code, 403)
