"""Atomic, same-currency transfers. No public mint/credit API.

Balances and paired debit/credit journal records commit together. PostgreSQL
row locks serialize concurrent spending. Provider settlement is a separate,
disabled integration until a contracted provider is configured and tested.
"""

from decimal import Decimal

from django.conf import settings
from django.db import transaction
from django.db.models import Sum
from django.utils import timezone
from rest_framework.exceptions import PermissionDenied, ValidationError

from apps.country_config.models import CountryFeatureFlag
from apps.profiles.permissions import is_blocked_either_direction
from apps.wallet.models import Wallet

from .models import Transfer


@transaction.atomic
def transfer(*, user, sender_id, recipient_id, amount, idempotency_key):
    if not getattr(settings, "WALLET_TRANSFERS_ENABLED", False):
        raise PermissionDenied("Transfers are not enabled.")
    amount = Decimal(amount)
    if not amount.is_finite() or amount <= 0 or amount.as_tuple().exponent < -2:
        raise ValidationError("Use a positive amount with at most two decimal places.")
    wallets = {
        str(w.pk): w
        for w in Wallet.objects.select_for_update(of=("self",))
        .filter(pk__in=[sender_id, recipient_id])
        .select_related("user__country", "currency")
        .order_by("pk")
    }
    sender = wallets.get(str(sender_id))
    recipient = wallets.get(str(recipient_id))
    if not sender or not recipient or sender.pk == recipient.pk or sender.user_id != user.id:
        raise PermissionDenied("Wallet unavailable.")
    if sender.currency_id != recipient.currency_id:
        raise ValidationError("Currencies must match.")
    existing = Transfer.objects.filter(sender=sender, idempotency_key=idempotency_key).first()
    if existing:
        if existing.recipient_id != recipient.pk or existing.amount != amount:
            raise ValidationError("Idempotency key reused with different data.")
        return existing
    if is_blocked_either_direction(sender.user_id, recipient.user_id):
        raise PermissionDenied("Recipient unavailable.")
    for wallet in (sender, recipient):
        country = wallet.user.country
        if (
            wallet.is_frozen
            or not wallet.is_verified
            or not wallet.user.is_active
            or not wallet.currency.is_active
        ):
            raise PermissionDenied("Verified active wallets are required.")
        if (
            not country
            or not country.is_active
            or not CountryFeatureFlag.objects.filter(
                country=country, feature_key="wallet", is_enabled=True
            ).exists()
        ):
            raise PermissionDenied("Wallet not available in this market.")
    country = sender.user.country
    spent = Transfer.objects.filter(sender=sender, created_at__date=timezone.now().date()).aggregate(
        total=Sum("amount")
    )["total"] or Decimal(0)
    if country.max_daily_transaction_limit <= 0 or spent + amount > country.max_daily_transaction_limit:
        raise ValidationError("Daily limit exceeded.")
    if sender.balance < amount:
        raise ValidationError("Insufficient funds.")
    if recipient.balance + amount > Decimal("9999999999999999.99"):
        raise ValidationError("Recipient balance limit exceeded.")
    sender.balance -= amount
    recipient.balance += amount
    sender.save(update_fields=["balance"])
    recipient.save(update_fields=["balance"])
    return Transfer.objects.create(
        sender=sender, recipient=recipient, amount=amount, idempotency_key=idempotency_key
    )
