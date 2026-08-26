"""Country configuration module.

This is the foundation of the platform's multi-country design. Every
other module (payments, KYC, tax, feature availability) should read
from these tables rather than branching on hardcoded country logic
(e.g. `if country == "SL"`). Sierra Leone is simply the first row
seeded into `Country`, not a special case in code.
"""

from django.db import models

from apps.core.models import BaseModel


class Currency(BaseModel):
    """ISO currency reference data (e.g. SLE, USD, GHS, NGN)."""

    code = models.CharField(max_length=3, unique=True, help_text="ISO 4217 currency code, e.g. SLE")
    name = models.CharField(max_length=64)
    symbol = models.CharField(max_length=8)
    decimal_places = models.PositiveSmallIntegerField(default=2)
    is_active = models.BooleanField(default=True)

    class Meta:
        verbose_name_plural = "currencies"
        ordering = ["code"]

    def __str__(self):
        return f"{self.code} ({self.symbol})"


class Country(BaseModel):
    """A market the platform operates in."""

    iso_code = models.CharField(max_length=2, unique=True, help_text="ISO 3166-1 alpha-2, e.g. SL")
    name = models.CharField(max_length=100)
    phone_code = models.CharField(max_length=8, help_text="International dialing code, e.g. +232")
    default_currency = models.ForeignKey(Currency, on_delete=models.PROTECT, related_name="countries")
    default_language = models.CharField(max_length=10, default="en", help_text="BCP-47 language tag")
    is_active = models.BooleanField(default=False, help_text="Whether the platform is live in this country")
    launch_date = models.DateField(null=True, blank=True)

    # KYC / compliance configuration (kept generic; concrete rules live in
    # the payments/authentication modules and reference this flag set)
    kyc_required_for_wallet = models.BooleanField(default=True)
    max_unverified_wallet_balance = models.DecimalField(
        max_digits=14,
        decimal_places=2,
        default=0,
        help_text="Wallet balance ceiling before KYC is mandatory, in default_currency",
    )
    max_daily_transaction_limit = models.DecimalField(
        max_digits=14,
        decimal_places=2,
        default=0,
        help_text="Max cumulative daily P2P/wallet transaction amount, in default_currency",
    )

    class Meta:
        verbose_name_plural = "countries"
        ordering = ["name"]

    def __str__(self):
        return self.name


class MobileMoneyProvider(BaseModel):
    """A mobile money / payment provider available in a given country.

    Concrete integration (API credentials, webhooks) belongs to the
    `apps.payments` module. This table only tracks *availability and
    configuration metadata* per country so the mobile app can present
    the right payment options without hardcoding provider lists.
    """

    country = models.ForeignKey(Country, on_delete=models.CASCADE, related_name="mobile_money_providers")
    name = models.CharField(max_length=100, help_text="e.g. Orange Money, Africell Money, MTN MoMo")
    provider_code = models.SlugField(max_length=50, help_text="Internal identifier used by apps.payments")
    is_active = models.BooleanField(default=True)

    class Meta:
        unique_together = ("country", "provider_code")
        ordering = ["country", "name"]

    def __str__(self):
        return f"{self.name} ({self.country.iso_code})"


class CountryFeatureFlag(BaseModel):
    """Enables/disables a platform feature (module) per country.

    e.g. "wallet", "marketplace", "video_calls", "transport" can be
    rolled out country-by-country as the super-app expands across Africa.
    """

    country = models.ForeignKey(Country, on_delete=models.CASCADE, related_name="feature_flags")
    feature_key = models.SlugField(
        max_length=64, help_text="e.g. wallet, marketplace, transport, jobs, events"
    )
    is_enabled = models.BooleanField(default=False)
    notes = models.CharField(max_length=255, blank=True)

    class Meta:
        unique_together = ("country", "feature_key")
        ordering = ["country", "feature_key"]

    def __str__(self):
        status = "ON" if self.is_enabled else "OFF"
        return f"{self.country.iso_code}:{self.feature_key} [{status}]"
