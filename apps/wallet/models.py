from django.conf import settings
from django.db import models

from apps.core.models import BaseModel


class Wallet(BaseModel):
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT)
    currency = models.ForeignKey("country_config.Currency", on_delete=models.PROTECT)
    balance = models.DecimalField(max_digits=18, decimal_places=2, default=0)
    is_verified = models.BooleanField(default=False)
    is_frozen = models.BooleanField(default=False)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["user", "currency"], name="unique_user_currency_wallet"),
            models.CheckConstraint(condition=models.Q(balance__gte=0), name="wallet_nonnegative"),
        ]
