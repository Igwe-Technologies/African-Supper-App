from rest_framework import serializers

from .models import Country, CountryFeatureFlag, Currency, MobileMoneyProvider


class CurrencySerializer(serializers.ModelSerializer):
    class Meta:
        model = Currency
        fields = ["id", "code", "name", "symbol", "decimal_places", "is_active"]


class MobileMoneyProviderSerializer(serializers.ModelSerializer):
    class Meta:
        model = MobileMoneyProvider
        fields = ["id", "name", "provider_code", "is_active"]


class CountryFeatureFlagSerializer(serializers.ModelSerializer):
    class Meta:
        model = CountryFeatureFlag
        fields = ["feature_key", "is_enabled"]


class CountrySerializer(serializers.ModelSerializer):
    default_currency = CurrencySerializer(read_only=True)
    mobile_money_providers = MobileMoneyProviderSerializer(many=True, read_only=True)
    feature_flags = CountryFeatureFlagSerializer(many=True, read_only=True)

    class Meta:
        model = Country
        fields = [
            "id",
            "iso_code",
            "name",
            "phone_code",
            "default_currency",
            "default_language",
            "is_active",
            "kyc_required_for_wallet",
            "max_unverified_wallet_balance",
            "max_daily_transaction_limit",
            "mobile_money_providers",
            "feature_flags",
        ]
