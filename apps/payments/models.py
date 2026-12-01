from django.conf import settings
from django.db import models

from apps.core.models import BaseModel


class PaymentIntent(BaseModel):
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT)
    amount = models.DecimalField(max_digits=18, decimal_places=2)
    currency = models.ForeignKey("country_config.Currency", on_delete=models.PROTECT)
    provider = models.CharField(max_length=32)
    status = models.CharField(max_length=16, default="pending")
    provider_reference = models.CharField(max_length=150, blank=True)
