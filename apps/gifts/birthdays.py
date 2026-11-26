"""Settle one birthday gift atomically through the existing wallet ledger."""

from decimal import Decimal
from uuid import NAMESPACE_URL, UUID, uuid5

from django.conf import settings
from django.db import transaction
from django.db.models import Q
from django.shortcuts import get_object_or_404
from rest_framework.exceptions import PermissionDenied, ValidationError

from apps.groups.models import Group
from apps.ledger.models import Transfer
from apps.ledger.services import transfer
from apps.notifications.birthdays import group_birthdays
from apps.notifications.models import Notification
from apps.notifications.realtime import invalidate_inbox
from apps.profiles.family import family_allows
from apps.wallet.models import Wallet

from .models import Gift, GiftReceipt

RATIOS = (Decimal("0.70"), Decimal("0.20"), Decimal("0.10"))
CENT = Decimal("0.01")


def settlement_wallets():
    if not (settings.BIRTHDAY_GIFTS_ENABLED and settings.WALLET_TRANSFERS_ENABLED):
        return None
    try:
        ids = (
            UUID(settings.BIRTHDAY_GIFT_PLATFORM_WALLET_ID),
            UUID(settings.BIRTHDAY_GIFT_CREATOR_POOL_WALLET_ID),
        )
    except (ValueError, TypeError, AttributeError):
        return None
    return ids if ids[0] != ids[1] else None


def catalogue(user):
    fee_wallets = settlement_wallets()
    if not fee_wallets or not family_allows(user.pk, "purchases_allowed"):
        return Gift.objects.none()
    currency_id = Wallet.objects.filter(pk=fee_wallets[0], is_frozen=False, is_verified=True).values(
        "currency_id"
    )
    pool_currency = Wallet.objects.filter(pk=fee_wallets[1], is_frozen=False, is_verified=True).values(
        "currency_id"
    )
    owned_currencies = Wallet.objects.filter(user=user, is_frozen=False, is_verified=True).values(
        "currency_id"
    )
    return (
        Gift.objects.filter(
            is_active=True,
            coin_cost__gt=0,
            currency_id__in=currency_id,
        )
        .filter(currency_id__in=pool_currency)
        .filter(currency_id__in=owned_currencies)
        .select_related("currency")
        .order_by("coin_cost", "price", "id")
    )


@transaction.atomic
def send(*, user, group, recipient, gift_id, expected_price, expected_coins, client_id):
    fee_wallets = settlement_wallets()
    if not fee_wallets or not family_allows(user.pk, "purchases_allowed"):
        raise PermissionDenied("Birthday gift payments are unavailable.")
    if recipient == user.pk:
        raise ValidationError("Choose another member's birthday.")

    group = get_object_or_404(Group.objects.select_for_update(), pk=group.pk)
    if not group.memberships.filter(user=user, accepted=True).exists():
        raise PermissionDenied("Birthday gifts require current group membership.")

    gift = get_object_or_404(
        Gift.objects.select_for_update(of=("self",)).select_related("currency"), pk=gift_id
    )
    keys = tuple(uuid5(NAMESPACE_URL, f"echo/birthday-gift/{client_id}/{share}") for share in range(3))
    wallets = list(
        Wallet.objects.select_for_update(of=("self",))
        .filter(currency=gift.currency)
        .filter(Q(user_id__in=(user.pk, recipient)) | Q(pk__in=fee_wallets))
        .order_by("pk")
    )
    by_id = {wallet.pk: wallet for wallet in wallets}
    owned = {wallet.user_id: wallet for wallet in wallets}
    sender = owned.get(user.pk)
    recipient_wallet = owned.get(recipient)
    if (
        not sender
        or not recipient_wallet
        or len(wallets) != 4
        or not all(key in by_id for key in fee_wallets)
    ):
        raise PermissionDenied("Verified wallets in the gift currency are required.")

    prior = (
        GiftReceipt.objects.filter(transfer__sender=sender, transfer__idempotency_key=keys[0])
        .select_related("transfer", "platform_transfer", "creator_pool_transfer")
        .first()
    )
    if prior:
        if (
            prior.gift_id != gift.id
            or prior.birthday_group_id != group.id
            or prior.transfer.recipient_id != recipient_wallet.id
            or prior.coin_cost_at_purchase != expected_coins
            or receipt_total(prior) != expected_price
        ):
            raise ValidationError("This gift request ID is already in use.")
        return prior, False

    if not gift.is_active or gift.coin_cost != expected_coins or gift.price != expected_price:
        raise ValidationError("This gift changed. Reopen the catalogue and confirm the current price.")
    get_object_or_404(group_birthdays(group, user).select_for_update(of=("self",)), user_id=recipient)
    shares = tuple(gift.price * ratio for ratio in RATIOS)
    if any(share != share.quantize(CENT) or share <= 0 for share in shares):
        raise ValidationError("This gift does not have an exact 70/20/10 split at the currency precision.")
    if Transfer.objects.filter(sender=sender, idempotency_key__in=keys).exists():
        raise ValidationError("This gift request ID is already in use.")
    transfers = [
        transfer(
            user=user,
            sender_id=sender.pk,
            recipient_id=target.pk,
            amount=amount.quantize(CENT),
            idempotency_key=key,
        )
        for target, amount, key in zip(
            (recipient_wallet, by_id[fee_wallets[0]], by_id[fee_wallets[1]]), shares, keys, strict=True
        )
    ]
    receipt = GiftReceipt.objects.create(
        gift=gift,
        transfer=transfers[0],
        platform_transfer=transfers[1],
        creator_pool_transfer=transfers[2],
        birthday_group=group,
        coin_cost_at_purchase=gift.coin_cost,
    )
    Notification.objects.create(
        user_id=recipient, kind="birthday_gift", text="You received a birthday gift in your Echo Wallet."
    )
    invalidate_inbox(recipient)
    return receipt, True


def receipt_total(receipt):
    return receipt.transfer.amount + receipt.platform_transfer.amount + receipt.creator_pool_transfer.amount
