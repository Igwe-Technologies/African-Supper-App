from decimal import Decimal

from django.conf import settings
from django.db.models import Q
from rest_framework import serializers, viewsets
from rest_framework.decorators import action
from rest_framework.response import Response

from apps.core.features import Pages
from apps.ledger.models import Transfer
from apps.ledger.services import transfer

from .models import Wallet


class WalletSerializer(serializers.ModelSerializer):
    class Meta:
        model = Wallet
        fields = ["id", "currency", "balance", "is_verified", "is_frozen"]
        read_only_fields = fields


class TransferRequest(serializers.Serializer):
    sender = serializers.UUIDField()
    recipient = serializers.UUIDField()
    amount = serializers.DecimalField(max_digits=18, decimal_places=2, min_value=Decimal("0.01"))
    idempotency_key = serializers.UUIDField()


class WalletViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = WalletSerializer
    pagination_class = Pages

    def get_queryset(self):
        return Wallet.objects.filter(user=self.request.user).order_by("created_at")

    @action(detail=False, methods=["get"])
    def capabilities(self, request):
        return Response({"transfers_enabled": bool(getattr(settings, "WALLET_TRANSFERS_ENABLED", False))})

    @action(detail=False, methods=["post"])
    def send(self, request):
        from rest_framework.exceptions import PermissionDenied

        from apps.profiles.family import family_allows

        if not family_allows(request.user.id, "purchases_allowed"):
            raise PermissionDenied("Transfers are restricted by your family settings.")
        s = TransferRequest(data=request.data)
        s.is_valid(raise_exception=True)
        d = s.validated_data
        t = transfer(
            user=request.user,
            sender_id=d["sender"],
            recipient_id=d["recipient"],
            amount=d["amount"],
            idempotency_key=d["idempotency_key"],
        )
        return Response({"id": str(t.id), "amount": str(t.amount)}, status=201)

    @action(detail=False, methods=["get"])
    def history(self, request):
        qs = (
            Transfer.objects.filter(Q(sender__user=request.user) | Q(recipient__user=request.user))
            .select_related("sender", "recipient")
            .order_by("-created_at")
        )
        return self.get_paginated_response(
            [
                {
                    "id": str(t.id),
                    "amount": str(t.amount),
                    "direction": "sent" if t.sender.user_id == request.user.id else "received",
                    "currency_id": str(t.sender.currency_id),
                    "created_at": t.created_at,
                }
                for t in self.paginate_queryset(qs)
            ]
        )
