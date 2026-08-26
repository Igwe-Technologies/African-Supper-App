"""Seed initial country/currency configuration data.

Sierra Leone is the first launch market, but this command is written so
that adding a second country later is just another `get_or_create` block,
not a code change elsewhere in the platform.

Usage:
    python manage.py seed_countries
"""

from django.core.management.base import BaseCommand
from django.db import transaction

from apps.country_config.models import Country, CountryFeatureFlag, Currency, MobileMoneyProvider

# Feature keys correspond to the modules listed in the product backlog.
# Sierra Leone launches with the "day one" module set enabled; larger
# future modules (transport, jobs, events) start disabled until built.
DEFAULT_FEATURE_FLAGS = {
    "messaging": True,
    "voice_calls": True,
    "video_calls": True,
    "groups": True,
    "social_feed": True,
    "stories": True,
    "marketplace": True,
    "business_accounts": True,
    "wallet": False,  # enabled once a licensed payment partner is integrated
    "p2p_transfer": False,
    "virtual_gifts": False,
    "creator_economy": False,
    "transport": False,
    "delivery": False,
    "jobs": False,
    "events": False,
}


class Command(BaseCommand):
    help = "Seed Sierra Leone (and currency) as the first country configuration"

    @transaction.atomic
    def handle(self, *args, **options):
        sle, created = Currency.objects.get_or_create(
            code="SLE",
            defaults={
                "name": "Sierra Leonean Leone",
                "symbol": "Le",
                "decimal_places": 2,
                "is_active": True,
            },
        )
        self.stdout.write(self.style.SUCCESS(f"Currency SLE {'created' if created else 'already exists'}"))

        usd, _ = Currency.objects.get_or_create(
            code="USD",
            defaults={"name": "US Dollar", "symbol": "$", "decimal_places": 2, "is_active": True},
        )
        self.stdout.write(self.style.SUCCESS("Currency USD ensured (reference/backup currency)"))

        sierra_leone, created = Country.objects.get_or_create(
            iso_code="SL",
            defaults={
                "name": "Sierra Leone",
                "phone_code": "+232",
                "default_currency": sle,
                "default_language": "en",
                "is_active": True,
                "kyc_required_for_wallet": True,
                "max_unverified_wallet_balance": 500,
                "max_daily_transaction_limit": 5000,
            },
        )
        self.stdout.write(
            self.style.SUCCESS(f"Country Sierra Leone {'created' if created else 'already exists'}")
        )

        providers = [
            ("Orange Money", "orange_money"),
            ("Africell Money", "africell_money"),
            ("QMoney", "qmoney"),
        ]
        for name, code in providers:
            _, created = MobileMoneyProvider.objects.get_or_create(
                country=sierra_leone,
                provider_code=code,
                defaults={"name": name, "is_active": True},
            )
            self.stdout.write(
                self.style.SUCCESS(f"Provider {name} {'created' if created else 'already exists'}")
            )

        for key, enabled in DEFAULT_FEATURE_FLAGS.items():
            _, created = CountryFeatureFlag.objects.get_or_create(
                country=sierra_leone,
                feature_key=key,
                defaults={"is_enabled": enabled},
            )

        self.stdout.write(self.style.SUCCESS("Feature flags ensured for Sierra Leone"))
        self.stdout.write(self.style.SUCCESS("Done."))
