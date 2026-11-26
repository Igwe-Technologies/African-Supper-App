from django.db import models

from apps.core.models import BaseModel


class Gift(BaseModel):
    name = models.CharField(max_length=60)
    coin_cost = models.PositiveIntegerField(null=True, blank=True)
    price = models.DecimalField(max_digits=14, decimal_places=2)
    currency = models.ForeignKey("country_config.Currency", on_delete=models.PROTECT)
    is_active = models.BooleanField(default=False)

    class Meta:
        constraints = [
            models.CheckConstraint(condition=models.Q(price__gt=0), name="gift_price_positive"),
            models.CheckConstraint(
                condition=models.Q(coin_cost__isnull=True) | models.Q(coin_cost__gt=0),
                name="gift_coin_cost_positive",
            ),
        ]


class GiftReceipt(BaseModel):
    gift = models.ForeignKey(Gift, on_delete=models.PROTECT)
    transfer = models.OneToOneField("ledger.Transfer", on_delete=models.PROTECT)
    platform_transfer = models.OneToOneField(
        "ledger.Transfer",
        on_delete=models.PROTECT,
        related_name="birthday_platform_receipt",
        null=True,
        blank=True,
    )
    creator_pool_transfer = models.OneToOneField(
        "ledger.Transfer",
        on_delete=models.PROTECT,
        related_name="birthday_creator_pool_receipt",
        null=True,
        blank=True,
    )
    birthday_group = models.ForeignKey("groups.Group", on_delete=models.SET_NULL, null=True, blank=True)
    coin_cost_at_purchase = models.PositiveIntegerField(null=True, blank=True)
