from rest_framework import viewsets
from rest_framework.permissions import AllowAny

from .models import Country
from .serializers import CountrySerializer


class CountryViewSet(viewsets.ReadOnlyModelViewSet):
    """Read-only public endpoint: mobile app fetches active countries and
    their currency/provider/feature configuration at startup so it never
    has to hardcode Sierra-Leone-specific values.
    """

    queryset = (
        Country.objects.filter(is_active=True)
        .select_related("default_currency")
        .prefetch_related("mobile_money_providers", "feature_flags")
    )
    serializer_class = CountrySerializer
    permission_classes = [AllowAny]
    http_method_names = ["get"]
