import uuid

from django.contrib.auth import get_user_model
from rest_framework.test import APITestCase

from apps.businesses.models import Business
from apps.country_config.models import Currency
from apps.marketplace.models import Listing
from apps.marketplace.reputation import reputation
from apps.notifications.models import Notification
from apps.orders.models import Order


class MarketplaceReputationTests(APITestCase):
    def setUp(self):
        user = get_user_model()
        self.seller = user.objects.create_user(email="seller@example.invalid")
        self.buyers = [user.objects.create_user(email=f"buyer{i}@example.invalid") for i in range(3)]
        self.currency = Currency.objects.create(code="SLE", name="Leone")
        self.client.force_authenticate(self.seller)
        response = self.client.post("/api/v1/businesses/", {"name": "Test shop", "is_published": True})
        self.assertEqual(response.status_code, 201)
        self.shop = Business.objects.get(pk=response.data["id"])
        self.payload = {
            "business": self.shop.id,
            "title": "Rice",
            "description": "Rice",
            "price": "10.00",
            "stock": 10,
            "currency": self.currency.id,
            "is_published": True,
        }
        posted = self.client.post("/api/v1/marketplace/listings/", self.payload)
        self.assertEqual(posted.status_code, 201, posted.data)
        self.listing = Listing.objects.get(pk=posted.data["id"])

    def order(self, buyer, status="completed"):
        return Order.objects.create(
            listing=self.listing,
            buyer=buyer,
            seller=self.seller,
            currency=self.currency,
            quantity=1,
            total=10,
            status=status,
            idempotency_key=uuid.uuid4(),
        )

    def rate(self, buyer, order, stars):
        self.client.force_authenticate(buyer)
        return self.client.post(f"/api/v1/orders/{order.id}/rate/", {"stars": stars})

    def test_repeat_buyer_cannot_trigger_takedown_and_low_ratings_cover_all_poster_listings(self):
        individual = Listing.objects.create(
            owner=self.seller,
            currency=self.currency,
            title="Personal",
            description="Used",
            stock=1,
            price=1,
            is_published=True,
        )
        for buyer in [self.buyers[0], self.buyers[0], self.buyers[1]]:
            order = self.order(buyer)
            self.assertEqual(self.rate(buyer, order, 2).status_code, 201)
            self.assertEqual(self.rate(buyer, order, 2).status_code, 200)
        self.assertEqual(reputation(self.seller.id)["buyers"], 2)
        self.listing.refresh_from_db()
        self.assertTrue(self.listing.is_published)
        self.assertEqual(self.rate(self.buyers[2], self.order(self.buyers[2]), 2).status_code, 201)
        self.assertTrue(reputation(self.seller.id)["restricted"])
        self.assertFalse(Listing.objects.filter(owner=self.seller, is_published=True).exists())
        for item in [individual, self.listing]:
            self.assertEqual(self.client.get(f"/api/v1/marketplace/listings/{item.id}/").status_code, 404)
        self.client.force_authenticate(self.seller)
        self.assertEqual(self.client.post("/api/v1/marketplace/listings/", self.payload).status_code, 403)
        self.assertEqual(
            self.client.patch(
                f"/api/v1/marketplace/listings/{individual.id}/", {"is_published": True}
            ).status_code,
            403,
        )
        self.assertTrue(Notification.objects.filter(user=self.seller, text__contains="taken down").exists())

    def test_foreign_business_and_invalid_reviews(self):
        self.client.force_authenticate(self.buyers[0])
        self.assertEqual(self.client.post("/api/v1/marketplace/listings/", self.payload).status_code, 400)
        pending = self.order(self.buyers[0], "pending")
        self.assertEqual(self.rate(self.buyers[0], pending, 1).status_code, 403)
        order = self.order(self.buyers[0])
        self.assertEqual(self.rate(self.seller, order, 1).status_code, 403)
        self.assertEqual(self.rate(self.buyers[0], order, 0).status_code, 400)
        self.assertEqual(self.rate(self.buyers[0], order, 5).status_code, 201)
        self.assertEqual(self.rate(self.buyers[0], order, 1).status_code, 400)
        self.assertEqual(reputation(self.seller.id, self.shop.id)["average"], 5)
        self.assertEqual(self.client.get("/api/v1/notifications/unread/").data["count"], 0)
        self.client.force_authenticate(self.seller)
        self.assertEqual(self.client.get("/api/v1/notifications/unread/").data["count"], 1)
        self.seller.refresh_from_db()
        self.assertTrue(self.seller.is_business_account)

    def test_low_business_score_is_enforced_even_when_overall_score_is_high(self):
        personal = Listing.objects.create(
            owner=self.seller,
            currency=self.currency,
            title="Personal",
            description="Used",
            stock=1,
            price=1,
            is_published=True,
        )
        for buyer in self.buyers:
            strong = self.order(buyer)
            strong.listing = personal
            strong.save(update_fields=["listing"])
            self.assertEqual(self.rate(buyer, strong, 5).status_code, 201)
            self.assertEqual(self.rate(buyer, self.order(buyer), 1).status_code, 201)
        self.assertFalse(reputation(self.seller.id)["restricted"])
        self.assertTrue(reputation(self.seller.id, self.shop.id)["restricted"])
        personal.refresh_from_db()
        self.listing.refresh_from_db()
        self.assertTrue(personal.is_published)
        self.assertFalse(self.listing.is_published)
        self.client.force_authenticate(self.seller)
        self.assertEqual(self.client.post("/api/v1/marketplace/listings/", self.payload).status_code, 403)
