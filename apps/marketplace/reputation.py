from django.db.models import Avg, Count
from rest_framework.exceptions import PermissionDenied

from apps.orders.models import SellerRating

from .models import MarketplaceAppeal

MIN_BUYERS = 3
LOWEST_AVERAGE = 2


ALL_LISTINGS = object()


def reputation(seller_id, business_id=ALL_LISTINGS):
    ratings = SellerRating.objects.filter(order__seller_id=seller_id)
    if business_id is not ALL_LISTINGS:
        ratings = ratings.filter(order__listing__business_id=business_id)
    # Weight each distinct buyer equally, including repeat buyers.
    scores = ratings.values("order__buyer_id").annotate(score=Avg("stars"))
    summary = scores.aggregate(average=Avg("score"), buyers=Count("score"))
    average, buyers = summary["average"], summary["buyers"]
    last_review = (
        MarketplaceAppeal.objects.filter(seller_id=seller_id, status="approved")
        .order_by("-reviewed_at")
        .values_list("reviewed_at", flat=True)
        .first()
    )
    enforcement = summary
    if last_review:
        enforcement = (
            ratings.filter(created_at__gt=last_review)
            .values("order__buyer_id")
            .annotate(score=Avg("stars"))
            .aggregate(average=Avg("score"), buyers=Count("score"))
        )
    return {
        "average": round(average, 2) if average is not None else None,
        "buyers": buyers,
        "restricted": enforcement["buyers"] >= MIN_BUYERS and enforcement["average"] <= LOWEST_AVERAGE,
    }


def check_posting(user, business_id):
    type(user).objects.select_for_update().get(pk=user.pk)
    if reputation(user.pk)["restricted"] or reputation(user.pk, business_id)["restricted"]:
        raise PermissionDenied(
            "Marketplace posting is paused: your rating is 2 stars or lower from at least 3 buyers."
        )
