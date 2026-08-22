from django.contrib import admin

from .models import Country, CountryFeatureFlag, Currency, MobileMoneyProvider


@admin.register(Currency)
class CurrencyAdmin(admin.ModelAdmin):
    list_display = ("code", "name", "symbol", "decimal_places", "is_active")
    search_fields = ("code", "name")


@admin.register(Country)
class CountryAdmin(admin.ModelAdmin):
    list_display = ("name", "iso_code", "default_currency", "is_active", "launch_date")
    list_filter = ("is_active", "default_currency")
    search_fields = ("name", "iso_code")


@admin.register(MobileMoneyProvider)
class MobileMoneyProviderAdmin(admin.ModelAdmin):
    list_display = ("name", "country", "provider_code", "is_active")
    list_filter = ("country", "is_active")


@admin.register(CountryFeatureFlag)
class CountryFeatureFlagAdmin(admin.ModelAdmin):
    list_display = ("country", "feature_key", "is_enabled")
    list_filter = ("country", "is_enabled")
