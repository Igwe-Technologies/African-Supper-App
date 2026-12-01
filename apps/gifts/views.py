from django.db.models import F
from rest_framework import serializers, viewsets
from rest_framework.decorators import action
from rest_framework.response import Response

from apps.core.features import Pages

from .models import Gift


class GiftSerializer(serializers.ModelSerializer):
    class Meta:
        model = Gift
        fields = ["id", "name", "coin_cost", "price", "currency"]
        read_only_fields = fields


class GiftSend(serializers.Serializer):
    recipient = serializers.UUIDField()
    idempotency_key = serializers.UUIDField()


class GiftViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = GiftSerializer
    pagination_class = Pages
    queryset = Gift.objects.filter(is_active=True).order_by(
        F("coin_cost").asc(nulls_last=True), "price", "id"
    )

    @action(detail=True, methods=["post"])
    def send(self, request, pk=None):
        self.get_object()
        return Response(
            {
                "detail": "Gift sending awaits the approved 70/20/10 allocation and settlement integration.",
                "code": "gift_settlement_unavailable",
            },
            status=503,
        )
