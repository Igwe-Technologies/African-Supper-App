from django.db import models

from apps.core.models import BaseModel


class Transfer(BaseModel):
    sender = models.ForeignKey("wallet.Wallet", on_delete=models.PROTECT, related_name="debits")
    recipient = models.ForeignKey("wallet.Wallet", on_delete=models.PROTECT, related_name="credits")
    amount = models.DecimalField(max_digits=18, decimal_places=2)
    idempotency_key = models.UUIDField()

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["sender", "idempotency_key"], name="unique_transfer_request"),
            models.CheckConstraint(condition=models.Q(amount__gt=0), name="transfer_positive"),
            models.CheckConstraint(
                condition=~models.Q(sender=models.F("recipient")), name="transfer_distinct_wallets"
            ),
        ]
