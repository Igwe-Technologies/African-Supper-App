from django.urls import reverse
from rest_framework import status
from rest_framework.test import APITestCase

from .models import Country, CountryFeatureFlag, Currency, MobileMoneyProvider


class CountryConfigAPITests(APITestCase):
    @classmethod
    def setUpTestData(cls):
        cls.currency = Currency.objects.create(
            code="SLE", name="Sierra Leonean Leone", symbol="Le", decimal_places=2
        )
        cls.country = Country.objects.create(
            iso_code="SL",
            name="Sierra Leone",
            phone_code="+232",
            default_currency=cls.currency,
            is_active=True,
        )
        MobileMoneyProvider.objects.create(
            country=cls.country, name="Orange Money", provider_code="orange_money"
        )
        CountryFeatureFlag.objects.create(
            country=cls.country, feature_key="messaging", is_enabled=True
        )

    def test_list_active_countries(self):
        url = reverse("country-list")
        response = self.client.get(url)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(len(response.data), 1)
        payload = response.data[0]
        self.assertEqual(payload["iso_code"], "SL")
        self.assertEqual(payload["default_currency"]["code"], "SLE")
        self.assertEqual(len(payload["mobile_money_providers"]), 1)
        self.assertEqual(len(payload["feature_flags"]), 1)

    def test_inactive_country_not_listed(self):
        Country.objects.create(
            iso_code="GH",
            name="Ghana",
            phone_code="+233",
            default_currency=self.currency,
            is_active=False,
        )
        url = reverse("country-list")
        response = self.client.get(url)
        codes = [c["iso_code"] for c in response.data]
        self.assertNotIn("GH", codes)
