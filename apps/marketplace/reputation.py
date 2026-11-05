from django.db.models import Avg, Count
from rest_framework.exceptions import PermissionDenied

from apps.orders.models import SellerRating

MIN_BUYERS = 3
LOWEST_AVERAGE = 2


def reputation(seller_id, business_id=None):
    ratings = SellerRating.objects.filter(order__seller_id=seller_id)
    if business_id is not None:
        ratings = ratings.filter(order__listing__business_id=business_id)
    # Weight each distinct buyer equally, including repeat buyers.
    scores = ratings.values("order__buyer_id").annotate(score=Avg("stars"))
    summary = scores.aggregate(average=Avg("score"), buyers=Count("score"))
    average, buyers = summary["average"], summary["buyers"]
    return {
        "average": round(average, 2) if average is not None else None,
        "buyers": buyers,
        "restricted": buyers >= MIN_BUYERS and average <= LOWEST_AVERAGE,
    }


def check_posting(user):
    type(user).objects.select_for_update().get(pk=user.pk)
    if reputation(user.pk)["restricted"]:
        raise PermissionDenied(
            "Marketplace posting is paused: your rating is 2 stars or lower from at least 3 buyers."
        )
