"""Seller-private appeals and auditable staff decisions."""

from django.contrib.auth import get_user_model
from django.db import transaction
from django.utils import timezone
from rest_framework.exceptions import PermissionDenied, ValidationError

from apps.notifications.models import Notification

from .models import Listing, MarketplaceAppeal
from .reputation import reputation


def submit_appeal(user, reason):
    with transaction.atomic():
        get_user_model().objects.select_for_update().get(pk=user.pk)
        if MarketplaceAppeal.objects.filter(seller=user, status="pending").exists():
            raise ValidationError("You already have an appeal awaiting review.")
        scopes = Listing.objects.filter(owner=user).values_list("business_id", flat=True).distinct()
        if not reputation(user.pk)["restricted"] and not any(
            reputation(user.pk, scope)["restricted"] for scope in scopes
        ):
            raise ValidationError("Your marketplace posting is not currently restricted.")
        return MarketplaceAppeal.objects.create(seller=user, reason=reason)


def review_appeal(appeal_id, reviewer, decision, reason):
    if (
        not reviewer.is_active
        or not reviewer.is_staff
        or not reviewer.has_perm("marketplace.change_marketplaceappeal")
    ):
        raise PermissionDenied("A marketplace reviewer must make this decision.")
    if decision not in ("approved", "rejected") or not reason.strip():
        raise ValidationError("Choose a decision and explain it.")
    with transaction.atomic():
        seller_id = MarketplaceAppeal.objects.get(pk=appeal_id).seller_id
        get_user_model().objects.select_for_update().get(pk=seller_id)
        appeal = MarketplaceAppeal.objects.select_for_update().get(pk=appeal_id)
        if reviewer.pk == seller_id:
            raise PermissionDenied("You cannot review your own appeal.")
        if appeal.status != "pending":
            raise ValidationError("This appeal has already been reviewed.")
        appeal.status = decision
        appeal.review_reason = reason
        appeal.reviewer = reviewer
        appeal.reviewed_at = timezone.now()
        appeal.save(update_fields=["status", "review_reason", "reviewer", "reviewed_at", "updated_at"])
        text = (
            "Your marketplace appeal was approved. Posting is restored; review your drafts before publishing."
            if decision == "approved"
            else "Your marketplace appeal was declined. Open Marketplace appeals to read the reason."
        )
        Notification.objects.create(
            user_id=seller_id, kind="marketplace_appeal", text=text, target_type="appeal", target_id=appeal.pk
        )
        return appeal
