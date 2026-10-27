from django.db import models

from apps.core.models import BaseModel


class Gift(BaseModel):
    name = models.CharField(max_length=60)
    price = models.DecimalField(max_digits=14, decimal_places=2)
    currency = models.ForeignKey("country_config.Currency", on_delete=models.PROTECT)
    is_active = models.BooleanField(default=False)

    class Meta:
        constraints = [models.CheckConstraint(condition=models.Q(price__gt=0), name="gift_price_positive")]


class GiftReceipt(BaseModel):
    gift = models.ForeignKey(Gift, on_delete=models.PROTECT)
    transfer = models.OneToOneField("ledger.Transfer", on_delete=models.PROTECT)
