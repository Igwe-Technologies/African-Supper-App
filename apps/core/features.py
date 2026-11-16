"""Product APIs: explicit ownership and bounded lists; no unauthenticated writes."""

from datetime import timedelta
from decimal import Decimal

from django.db import transaction
from django.db.models import Q
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework import serializers, viewsets
from rest_framework.decorators import action
from rest_framework.exceptions import PermissionDenied, ValidationError
from rest_framework.pagination import PageNumberPagination
from rest_framework.response import Response

from apps.businesses.models import Business
from apps.calls.models import Call
from apps.core.access import blocked_ids, visible_content
from apps.groups.models import Group, GroupMessage, Membership
from apps.marketplace.models import Listing
from apps.marketplace.reputation import check_posting, reputation
from apps.moderation.models import Report
from apps.notifications.models import Notification, Reminder
from apps.orders.models import Order, SellerRating
from apps.profiles.permissions import can_call, can_message, is_blocked_either_direction
from apps.profiles.serializers import PublicProfileSerializer
from apps.social.models import Comment, Like, Post
from apps.stories.models import Story


class Pages(PageNumberPagination):
    page_size = 30
    max_page_size = 100


class OwnedSerializer(serializers.ModelSerializer):
    def validate(self, data):
        for key in ("body", "title", "name"):
            if key in data and not data[key].strip():
                raise ValidationError({key: "Must not be blank."})
        return data


def creator_data(user, request):
    return PublicProfileSerializer(user.profile, context={"request": request}).data


class PostSerializer(OwnedSerializer):
    creator = serializers.SerializerMethodField()
    like_count = serializers.IntegerField(source="likes.count", read_only=True)
    comment_count = serializers.SerializerMethodField()
    liked_by_me = serializers.SerializerMethodField()

    def get_creator(self, obj):
        return creator_data(obj.author, self.context["request"])

    def get_comment_count(self, obj):
        return obj.comments.exclude(author_id__in=blocked_ids(self.context["request"].user)).count()

    def get_liked_by_me(self, obj):
        return obj.likes.filter(user=self.context["request"].user).exists()

    class Meta:
        model = Post
        fields = [
            "id",
            "author",
            "body",
            "audience",
            "created_at",
            "creator",
            "like_count",
            "comment_count",
            "liked_by_me",
        ]
        read_only_fields = ["id", "author", "created_at"]


class OwnedViewSet(viewsets.ModelViewSet):
    pagination_class = Pages
    owner_field = "owner"

    @transaction.atomic
    def update(self, request, *args, **kwargs):
        obj = self.get_object()
        self.check_owner(obj)
        type(obj).objects.select_for_update().get(pk=obj.pk)
        return super().update(request, *args, **kwargs)

    def perform_create(self, serializer):
        serializer.save(**{self.owner_field: self.request.user})

    def check_owner(self, obj):
        if getattr(obj, self.owner_field + "_id") != self.request.user.id:
            raise PermissionDenied("Only the owner may change this item.")

    def perform_update(self, serializer):
        self.check_owner(serializer.instance)
        serializer.save()

    def perform_destroy(self, obj):
        self.check_owner(obj)
        obj.delete()


class PostViewSet(OwnedViewSet):
    serializer_class = PostSerializer
    owner_field = "author"

    def get_queryset(self):
        return visible_content(Post.objects.filter(is_hidden=False), self.request.user).order_by(
            "-created_at"
        )

    @action(detail=True, methods=["post", "delete"])
    def like(self, request, pk=None):
        post = self.get_object()
        if request.method == "POST":
            Like.objects.get_or_create(post=post, user=request.user)
        else:
            Like.objects.filter(post=post, user=request.user).delete()
        return Response({"count": post.likes.count()})

    @action(detail=True, methods=["get", "post"])
    def comments(self, request, pk=None):
        post = self.get_object()
        if request.method == "POST":
            body = serializers.CharField(max_length=1000).run_validation(request.data.get("body"))
            comment = Comment.objects.create(post=post, author=request.user, body=body)
            return Response({"id": str(comment.id), "body": body}, status=201)
        qs = post.comments.exclude(author_id__in=blocked_ids(request.user)).order_by("-created_at")
        page = self.paginate_queryset(qs)
        return self.get_paginated_response(
            [
                {
                    "id": str(c.id),
                    "author": str(c.author_id),
                    "body": c.body,
                    "creator": creator_data(c.author, request),
                }
                for c in page
            ]
        )

    @action(detail=True, methods=["delete"], url_path="comments/(?P<comment_id>[^/.]+)")
    def delete_comment(self, request, pk=None, comment_id=None):
        comment = get_object_or_404(Comment, post=self.get_object(), pk=comment_id)
        if comment.author_id != request.user.id and comment.post.author_id != request.user.id:
            raise PermissionDenied()
        comment.delete()
        return Response(status=204)


class StorySerializer(OwnedSerializer):
    creator = serializers.SerializerMethodField()

    def get_creator(self, obj):
        return creator_data(obj.owner, self.context["request"])

    class Meta:
        model = Story
        fields = ["id", "owner", "body", "audience", "expires_at", "created_at", "creator"]
        read_only_fields = ["id", "owner", "expires_at", "created_at"]


class StoryViewSet(OwnedViewSet):
    serializer_class = StorySerializer

    def get_queryset(self):
        return visible_content(
            Story.objects.filter(expires_at__gt=timezone.now()), self.request.user, "owner"
        ).order_by("-created_at")

    def perform_create(self, serializer):
        serializer.save(owner=self.request.user, expires_at=timezone.now() + timedelta(hours=24))


class BusinessSerializer(OwnedSerializer):
    rating = serializers.SerializerMethodField()

    def get_rating(self, business):
        return reputation(business.owner_id, business.id)

    class Meta:
        model = Business
        fields = ["id", "owner", "name", "description", "is_published", "is_verified", "rating"]
        read_only_fields = ["id", "owner", "is_verified"]


class BusinessViewSet(OwnedViewSet):
    @transaction.atomic
    def perform_create(self, serializer):
        user = self.request.user
        type(user).objects.select_for_update().get(pk=user.pk)
        super().perform_create(serializer)
        type(user).objects.filter(pk=user.pk).update(is_business_account=True)

    @transaction.atomic
    def perform_destroy(self, obj):
        self.check_owner(obj)
        if Listing.objects.filter(business=obj).exists():
            raise ValidationError("Unpublish this business to hide its listings and preserve order history.")
        owner = self.request.user
        type(owner).objects.select_for_update().get(pk=owner.pk)
        super().perform_destroy(obj)
        if not Business.objects.filter(owner=owner).exists():
            type(owner).objects.filter(pk=owner.pk).update(is_business_account=False)

    serializer_class = BusinessSerializer

    def get_queryset(self):
        return (
            Business.objects.filter(Q(owner=self.request.user) | Q(is_published=True))
            .exclude(owner_id__in=blocked_ids(self.request.user))
            .order_by("-created_at")
        )


class ListingSerializer(OwnedSerializer):
    business_name = serializers.CharField(source="business.name", read_only=True, default=None)
    seller_rating = serializers.SerializerMethodField()

    def get_seller_rating(self, listing):
        cache = self.context.setdefault("seller_ratings", {})
        key = (listing.owner_id, listing.business_id)
        if key not in cache:
            cache[key] = reputation(*key)
        return cache[key]

    def validate_business(self, value):
        if self.instance and self.instance.business_id != getattr(value, "pk", None):
            raise ValidationError("The seller of an existing listing cannot change.")
        if value and (value.owner_id != self.context["request"].user.id or not value.is_published):
            raise ValidationError("Choose your own published business.")
        return value

    latitude = serializers.DecimalField(
        max_digits=4,
        decimal_places=2,
        min_value=Decimal(-90),
        max_value=Decimal(90),
        allow_null=True,
        required=False,
    )
    longitude = serializers.DecimalField(
        max_digits=5,
        decimal_places=2,
        min_value=Decimal(-180),
        max_value=Decimal(180),
        allow_null=True,
        required=False,
    )
    distance_km = serializers.FloatField(read_only=True)

    def validate(self, data):
        data = super().validate(data)
        lat = data.get("latitude", getattr(self.instance, "latitude", None))
        lon = data.get("longitude", getattr(self.instance, "longitude", None))
        if (lat is None) != (lon is None):
            raise ValidationError("Provide both approximate trading coordinates or neither.")
        return data

    price = serializers.DecimalField(max_digits=14, decimal_places=2, min_value=Decimal(0))

    class Meta:
        model = Listing
        fields = [
            "id",
            "owner",
            "business",
            "business_name",
            "seller_rating",
            "title",
            "description",
            "price",
            "currency",
            "stock",
            "is_published",
            "trading_area",
            "latitude",
            "longitude",
            "distance_km",
        ]
        read_only_fields = ["id", "owner"]

    def validate_currency(self, value):
        if not value.is_active:
            raise ValidationError("Inactive currency.")
        return value


class ListingViewSet(OwnedViewSet):
    @action(detail=False, methods=["get", "post"])
    def appeals(self, request):
        from apps.marketplace.appeals import submit_appeal
        from apps.marketplace.models import MarketplaceAppeal

        if request.method == "POST":
            reason = serializers.CharField(min_length=20, max_length=2000).run_validation(
                request.data.get("reason")
            )
            submit_appeal(request.user, reason)
        items = MarketplaceAppeal.objects.filter(seller=request.user).order_by("-created_at")[:20]
        return Response(
            [
                {
                    "id": str(item.id),
                    "reason": item.reason,
                    "status": item.status,
                    "review_reason": item.review_reason,
                    "created_at": item.created_at,
                    "reviewed_at": item.reviewed_at,
                }
                for item in items
            ],
            status=201 if request.method == "POST" else 200,
        )

    @transaction.atomic
    def perform_create(self, serializer):
        business = serializer.validated_data.get("business")
        check_posting(self.request.user, business.pk if business else None)
        super().perform_create(serializer)

    @transaction.atomic
    def update(self, request, *args, **kwargs):
        listing = self.get_object()
        self.check_owner(listing)
        check_posting(request.user, listing.business_id)
        return super().update(request, *args, **kwargs)

    def perform_destroy(self, obj):
        self.check_owner(obj)
        # Preserve purchased listing references and order audit integrity.
        obj.is_published = False
        obj.is_hidden = True
        obj.save(update_fields=["is_published", "is_hidden"])

    serializer_class = ListingSerializer

    def get_queryset(self):
        from math import isfinite

        from django.db.models import F, FloatField, Value
        from django.db.models.functions import ACos, Cast, Cos, Greatest, Least, Radians, Sin

        qs = (
            Listing.objects.filter(is_hidden=False)
            .filter(
                Q(owner=self.request.user)
                | (Q(is_published=True) & (Q(business__isnull=True) | Q(business__is_published=True)))
            )
            .select_related("business")
            .exclude(owner_id__in=blocked_ids(self.request.user))
        )
        params = self.request.query_params
        term = params.get("q", "").strip()[:120]
        if term:
            qs = qs.filter(Q(title__icontains=term) | Q(description__icontains=term))
        area = params.get("area", "").strip()[:100]
        if area:
            qs = qs.filter(trading_area__icontains=area)
        if params.get("available") == "true":
            qs = qs.filter(stock__gt=0)
        if "lat" in params or "lon" in params:
            try:
                lat, lon = float(params["lat"]), float(params["lon"])
                if not isfinite(lat) or not isfinite(lon) or not -90 <= lat <= 90 or not -180 <= lon <= 180:
                    raise ValueError
            except (ValueError, KeyError):
                raise ValidationError("Supply valid latitude and longitude.") from None
            a = Radians(Cast(F("latitude"), FloatField()))
            b = Radians(Cast(F("longitude"), FloatField()))
            angle = Sin(a) * Sin(Radians(Value(lat))) + Cos(a) * Cos(Radians(Value(lat))) * Cos(
                b - Radians(Value(lon))
            )
            qs = qs.annotate(
                distance_km=ACos(Least(Value(1.0), Greatest(Value(-1.0), angle))) * Value(6371.0)
            )
            # Unknown coordinates must never appear as zero distance.
            qs = qs.filter(latitude__isnull=False, longitude__isnull=False)
            return qs.order_by("distance_km", "-created_at", "id")
        return qs.order_by("-created_at", "id")


class OrderSerializer(serializers.ModelSerializer):
    stars = serializers.IntegerField(source="rating.stars", read_only=True, default=None)
    listing_title = serializers.CharField(source="listing.title", read_only=True)

    class Meta:
        model = Order
        fields = [
            "id",
            "listing",
            "listing_title",
            "stars",
            "buyer",
            "seller",
            "quantity",
            "total",
            "currency",
            "status",
            "created_at",
        ]
        read_only_fields = fields


class OrderRequest(serializers.Serializer):
    listing = serializers.UUIDField()
    quantity = serializers.IntegerField(min_value=1, max_value=1000)
    idempotency_key = serializers.UUIDField()


class OrderViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = OrderSerializer
    pagination_class = Pages

    def get_queryset(self):
        return (
            Order.objects.filter(Q(buyer=self.request.user) | Q(seller=self.request.user))
            .select_related("rating", "listing")
            .order_by("-created_at")
        )

    def create(self, request):
        from apps.profiles.family import family_allows

        if not family_allows(request.user.id, "purchases_allowed"):
            raise PermissionDenied("Purchases are restricted by your family settings.")
        inp = OrderRequest(data=request.data)
        inp.is_valid(raise_exception=True)
        d = inp.validated_data
        with transaction.atomic():
            # User lock serializes duplicate requests even for different listings.
            type(request.user).objects.select_for_update().get(pk=request.user.pk)
            existing = Order.objects.filter(buyer=request.user, idempotency_key=d["idempotency_key"]).first()
            if existing:
                if existing.listing_id != d["listing"] or existing.quantity != d["quantity"]:
                    raise ValidationError("Idempotency key reused with different data.")
                return Response(OrderSerializer(existing).data)
            listing = get_object_or_404(
                Listing.objects.select_for_update(), pk=d["listing"], is_published=True, is_hidden=False
            )
            if (
                listing.business_id
                and not Business.objects.filter(pk=listing.business_id, is_published=True).exists()
            ):
                raise ValidationError("Business is unpublished.")
            if listing.owner_id == request.user.id or is_blocked_either_direction(
                request.user.id, listing.owner_id
            ):
                raise PermissionDenied()
            if listing.stock < d["quantity"]:
                raise ValidationError("Insufficient stock.")
            listing.stock -= d["quantity"]
            listing.save(update_fields=["stock"])
            order = Order.objects.create(
                listing=listing,
                buyer=request.user,
                seller=listing.owner,
                quantity=d["quantity"],
                total=listing.price * d["quantity"],
                currency=listing.currency,
                idempotency_key=d["idempotency_key"],
            )
            Notification.objects.create(
                user_id=order.seller_id, kind="order", text="You received a marketplace order."
            )
        return Response(OrderSerializer(order).data, status=201)

    @action(detail=True, methods=["post"])
    def transition(self, request, pk=None):
        self.get_object()
        with transaction.atomic():
            order = Order.objects.select_for_update().get(pk=pk)
            state = request.data.get("status")
            allowed = {"pending": {"accepted", "cancelled"}, "accepted": {"completed", "cancelled"}}
            if state not in allowed.get(order.status, set()):
                raise ValidationError("Invalid transition.")
            if state == "accepted" and request.user.id != order.seller_id:
                raise PermissionDenied()
            if state == "completed" and request.user.id != order.buyer_id:
                raise PermissionDenied("Buyer confirms receipt.")
            if state == "cancelled":
                listing = Listing.objects.select_for_update().get(pk=order.listing_id)
                listing.stock += order.quantity
                listing.save(update_fields=["stock"])
            order.status = state
            order.save(update_fields=["status"])
            recipient = order.buyer_id if request.user.id == order.seller_id else order.seller_id
            Notification.objects.create(
                user_id=recipient, kind="order", text=f"Your marketplace order was {state}."
            )
        return Response(OrderSerializer(order).data)

    @action(detail=True, methods=["post"])
    @transaction.atomic
    def rate(self, request, pk=None):
        order = self.get_object()
        if order.buyer_id != request.user.pk or order.status != "completed":
            raise PermissionDenied("Only the buyer of a completed order can rate the seller.")
        stars = serializers.IntegerField(min_value=1, max_value=5).run_validation(request.data.get("stars"))
        type(request.user).objects.select_for_update().get(pk=order.seller_id)
        rating, created = SellerRating.objects.get_or_create(order=order, defaults={"stars": stars})
        if not created:
            if stars != rating.stars:
                raise ValidationError("You already rated this order.")
            return Response({"stars": rating.stars})
        summary = reputation(order.seller_id)
        posted = Listing.objects.filter(owner_id=order.seller_id, is_published=True)
        if summary["restricted"]:
            posted.update(is_published=False)
            notice = "Marketplace posting is paused and your listings were taken down because of low buyer ratings."
        elif reputation(order.seller_id, order.listing.business_id)["restricted"]:
            posted.filter(business_id=order.listing.business_id).update(is_published=False)
            notice = "Posting for this seller profile is paused and its listings were taken down because of low buyer ratings."
        else:
            notice = "A buyer rated their completed marketplace order."
        Notification.objects.create(user_id=order.seller_id, kind="rating", text=notice)
        return Response({"stars": stars}, status=201)


class GroupSerializer(OwnedSerializer):
    class Meta:
        model = Group
        fields = ["id", "owner", "name", "created_at"]
        read_only_fields = ["id", "owner", "created_at"]


class GroupViewSet(OwnedViewSet):
    serializer_class = GroupSerializer

    def get_queryset(self):
        from apps.profiles.family import family_allows

        if not family_allows(self.request.user.id, "groups_allowed"):
            return Group.objects.none()
        return Group.objects.filter(memberships__user=self.request.user, memberships__accepted=True).order_by(
            "-created_at"
        )

    @transaction.atomic
    def perform_create(self, serializer):
        from apps.profiles.family import family_allows

        if not family_allows(self.request.user.id, "groups_allowed"):
            raise PermissionDenied("Group access is restricted by your family settings.")
        group = serializer.save(owner=self.request.user)
        Membership.objects.create(group=group, user=self.request.user, accepted=True)

    @action(detail=True, methods=["get"])
    def members(self, request, pk=None):
        group = self.get_object()
        qs = (
            group.memberships.exclude(user_id__in=blocked_ids(request.user))
            .select_related("user__profile")
            .order_by("created_at")
        )
        if group.owner_id != request.user.id:
            qs = qs.filter(accepted=True)
        return self.get_paginated_response(
            [
                {**creator_data(m.user, request), "id": str(m.id), "accepted": m.accepted}
                for m in self.paginate_queryset(qs)
            ]
        )

    @action(detail=True, methods=["post"])
    def invite(self, request, pk=None):
        group = self.get_object()
        self.check_owner(group)
        user_id = serializers.UUIDField().run_validation(request.data.get("user_id"))
        from apps.profiles.models import Profile

        profile = get_object_or_404(Profile, user_id=user_id, user__is_active=True)
        if not can_message(request.user.id, profile):
            raise PermissionDenied()
        Membership.objects.get_or_create(group=group, user_id=user_id)
        return Response({"detail": "Invitation created."}, status=201)

    @action(detail=False, methods=["get"])
    def invitations(self, request):
        rows = (
            Membership.objects.filter(user=request.user, accepted=False)
            .exclude(group__owner_id__in=blocked_ids(request.user))
            .select_related("group")
            .order_by("-created_at")
        )
        return self.get_paginated_response(
            [{"group_id": str(m.group_id), "name": m.group.name} for m in self.paginate_queryset(rows)]
        )

    @action(detail=True, methods=["post"])
    def accept(self, request, pk=None):
        from apps.profiles.family import family_allows

        if not family_allows(request.user.id, "groups_allowed"):
            raise PermissionDenied("Group access is restricted by your family settings.")
        membership = get_object_or_404(Membership, user=request.user, group_id=pk, accepted=False)
        if is_blocked_either_direction(request.user.id, membership.group.owner_id):
            raise PermissionDenied()
        membership.accepted = True
        membership.save(update_fields=["accepted"])
        return Response({"detail": "Joined."})

    @action(detail=True, methods=["post"])
    def leave(self, request, pk=None):
        group = self.get_object()
        if group.owner_id == request.user.id:
            raise ValidationError("Owner must delete the group instead.")
        Membership.objects.filter(group=group, user=request.user).delete()
        return Response(status=204)

    @action(detail=True, methods=["delete"], url_path="members/(?P<user_id>[^/.]+)")
    def remove_member(self, request, pk=None, user_id=None):
        group = self.get_object()
        self.check_owner(group)
        if str(user_id) == str(group.owner_id):
            raise ValidationError("Cannot remove owner.")
        Membership.objects.filter(group=group, user_id=user_id).delete()
        return Response(status=204)

    @action(detail=True, methods=["get", "post"])
    def messages(self, request, pk=None):
        group = self.get_object()
        if request.method == "POST":
            body = serializers.CharField(max_length=4000).run_validation(request.data.get("body"))
            msg = GroupMessage.objects.create(group=group, author=request.user, body=body)
            return Response({"id": str(msg.id), "body": msg.body}, status=201)
        qs = group.messages.exclude(author_id__in=blocked_ids(request.user)).order_by("-created_at")
        return self.get_paginated_response(
            [
                {
                    "id": str(m.id),
                    "author": str(m.author_id),
                    "body": m.body,
                    "created_at": m.created_at,
                    "creator": creator_data(m.author, request),
                }
                for m in self.paginate_queryset(qs)
            ]
        )


class NotificationSerializer(serializers.ModelSerializer):
    class Meta:
        model = Notification
        fields = ["id", "kind", "text", "read_at", "created_at"]
        read_only_fields = fields


class NotificationViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = NotificationSerializer
    pagination_class = Pages

    def get_queryset(self):
        return Notification.objects.filter(user=self.request.user).order_by("-created_at")

    @action(detail=False, methods=["get"])
    def unread(self, request):
        items = self.get_queryset()
        return Response(
            {
                "count": items.filter(read_at__isnull=True).count(),
                "latest": items.values_list("pk", flat=True).first(),
            }
        )

    @action(detail=True, methods=["post"])
    def read(self, request, pk=None):
        n = self.get_object()
        n.read_at = timezone.now()
        n.save(update_fields=["read_at"])
        return Response(self.get_serializer(n).data)


class ReminderSerializer(OwnedSerializer):
    target = serializers.SerializerMethodField()

    def get_target(self, obj):
        from apps.notifications.targets import resolve_target

        return resolve_target(obj.user, obj.target_type, obj.target_id)

    def validate(self, data):
        from apps.notifications.targets import resolve_target

        data = super().validate(data)
        kind = data.get("target_type", getattr(self.instance, "target_type", ""))
        ident = data.get("target_id", getattr(self.instance, "target_id", None))
        if bool(kind) != bool(ident):
            raise ValidationError("Supply both target type and ID, or neither.")
        if kind and not resolve_target(self.context["request"].user, kind, ident):
            raise ValidationError("This reminder target is unavailable.")
        return data

    class Meta:
        model = Reminder
        fields = [
            "id",
            "title",
            "due_at",
            "delivered_at",
            "target_type",
            "target_id",
            "completed_at",
            "target",
        ]
        read_only_fields = ["id", "delivered_at", "completed_at", "target"]

    def validate_due_at(self, value):
        if value <= timezone.now():
            raise ValidationError("Choose a future time.")
        return value


class ReminderViewSet(OwnedViewSet):
    serializer_class = ReminderSerializer
    owner_field = "user"

    @action(detail=False, methods=["get", "post", "delete"], url_path="push-device")
    def push_device(self, request):
        from django.conf import settings

        from apps.authentication.models import Device

        enabled = getattr(settings, "REMINDER_PUSH_ENABLED", False)
        if request.method == "GET":
            return Response({"available": enabled})
        session_id = request.auth.get("session_id") if request.auth else None
        device = Device.objects.filter(pk=session_id, user=request.user, is_revoked=False).first()
        if not device:
            raise PermissionDenied("Sign in again to manage this device.")
        if request.method == "DELETE":
            device.push_token = ""
        else:
            if not enabled:
                raise ValidationError("Push notifications are not configured on this server.")
            token = request.data.get("token", "")
            if not isinstance(token, str) or not 20 <= len(token) <= 255 or any(c.isspace() for c in token):
                raise ValidationError("Invalid notification registration.")
            # One installation must never keep delivering for a previous account.
            Device.objects.filter(push_token=token).exclude(pk=device.pk).update(push_token="")
            device.push_token = token
        device.save(update_fields=["push_token"])
        return Response({"enabled": bool(device.push_token)})

    def get_queryset(self):
        return Reminder.objects.filter(user=self.request.user).order_by("due_at")

    def perform_update(self, serializer):
        self.check_owner(serializer.instance)
        if "due_at" in serializer.validated_data:
            serializer.save(delivered_at=None, completed_at=None)
        else:
            serializer.save()

    @action(detail=True, methods=["post"])
    def complete(self, request, pk=None):
        r = self.get_object()
        r.completed_at = timezone.now()
        r.save(update_fields=["completed_at"])
        return Response(self.get_serializer(r).data)


class ReportSerializer(serializers.ModelSerializer):
    class Meta:
        model = Report
        fields = ["id", "target_type", "target_id", "reason", "status", "created_at"]
        read_only_fields = ["id", "status", "created_at"]


class ReportViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = ReportSerializer
    pagination_class = Pages

    def get_queryset(self):
        return Report.objects.filter(reporter=self.request.user).order_by("-created_at")

    def create(self, request):
        s = self.get_serializer(data=request.data)
        s.is_valid(raise_exception=True)
        kind = s.validated_data["target_type"]
        ident = s.validated_data["target_id"]
        if kind == "post":
            get_object_or_404(visible_content(Post.objects.filter(is_hidden=False), request.user), pk=ident)
        elif kind == "listing":
            get_object_or_404(Listing, is_published=True, is_hidden=False, pk=ident)
        else:
            get_object_or_404(type(request.user), pk=ident, is_active=True)
        s.save(reporter=request.user)
        return Response(s.data, status=201)


class CallSerializer(serializers.ModelSerializer):
    class Meta:
        model = Call
        fields = ["id", "caller", "recipient", "kind", "status", "expires_at"]
        read_only_fields = ["id", "caller", "status", "expires_at"]


class CallViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = CallSerializer
    pagination_class = Pages

    def get_queryset(self):
        return Call.objects.filter(Q(caller=self.request.user) | Q(recipient=self.request.user)).order_by(
            "-created_at"
        )

    def create(self, request):
        s = self.get_serializer(data=request.data)
        s.is_valid(raise_exception=True)
        recipient = s.validated_data["recipient"]
        if (
            recipient == request.user
            or not recipient.is_active
            or not can_call(request.user.id, recipient.profile)
        ):
            raise PermissionDenied()
        s.save(caller=request.user, expires_at=timezone.now() + timedelta(minutes=1))
        return Response(s.data, status=201)

    @action(detail=True, methods=["post"])
    def transition(self, request, pk=None):
        self.get_object()
        with transaction.atomic():
            call = Call.objects.select_for_update().get(pk=pk)
            state = request.data.get("status")
            if state not in {"accepted", "declined", "ended"}:
                raise ValidationError("Invalid status.")
            if call.status in {"ended", "declined"}:
                raise ValidationError("Call already ended.")
            if state in {"accepted", "declined"} and (
                request.user.id != call.recipient_id or call.status != "ringing"
            ):
                raise PermissionDenied()
            if state == "accepted" and (
                call.expires_at <= timezone.now() or not can_call(call.caller_id, call.recipient.profile)
            ):
                raise PermissionDenied("Call expired or unavailable.")
            call.status = state
            call.save(update_fields=["status"])
        return Response(self.get_serializer(call).data)
