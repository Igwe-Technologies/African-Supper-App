from django.conf import settings
from django.db import models

from apps.core.models import BaseModel


class Listing(BaseModel):
    owner = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    business = models.ForeignKey("businesses.Business", on_delete=models.PROTECT, null=True, blank=True)
    title = models.CharField(max_length=120)
    description = models.TextField(max_length=4000)
    price = models.DecimalField(max_digits=14, decimal_places=2)
    currency = models.ForeignKey("country_config.Currency", on_delete=models.PROTECT)
    stock = models.PositiveIntegerField(default=0)
    is_published = models.BooleanField(default=False)
    is_hidden = models.BooleanField(default=False)

    trading_area = models.CharField(max_length=100, blank=True)
    latitude = models.DecimalField(max_digits=4, decimal_places=2, null=True, blank=True)
    longitude = models.DecimalField(max_digits=5, decimal_places=2, null=True, blank=True)

    class Meta:
        constraints = [
            models.CheckConstraint(condition=models.Q(price__gte=0), name="listing_price_nonnegative")
        ]
