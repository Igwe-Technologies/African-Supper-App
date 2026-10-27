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
from apps.moderation.models import Report
from apps.notifications.models import Notification, Reminder
from apps.orders.models import Order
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
    class Meta:
        model = Business
        fields = ["id", "owner", "name", "description", "is_published", "is_verified"]
        read_only_fields = ["id", "owner", "is_verified"]


class BusinessViewSet(OwnedViewSet):
    serializer_class = BusinessSerializer

    def get_queryset(self):
        return (
            Business.objects.filter(Q(owner=self.request.user) | Q(is_published=True))
            .exclude(owner_id__in=blocked_ids(self.request.user))
            .order_by("-created_at")
        )


class ListingSerializer(OwnedSerializer):
    price = serializers.DecimalField(max_digits=14, decimal_places=2, min_value=Decimal(0))

    class Meta:
        model = Listing
        fields = ["id", "owner", "title", "description", "price", "currency", "stock", "is_published"]
        read_only_fields = ["id", "owner"]

    def validate_currency(self, value):
        if not value.is_active:
            raise ValidationError("Inactive currency.")
        return value


class ListingViewSet(OwnedViewSet):
    def perform_destroy(self, obj):
        self.check_owner(obj)
        # Preserve purchased listing references and order audit integrity.
        obj.is_published = False
        obj.is_hidden = True
        obj.save(update_fields=["is_published", "is_hidden"])

    serializer_class = ListingSerializer

    def get_queryset(self):
        return (
            Listing.objects.filter(is_hidden=False)
            .filter(Q(owner=self.request.user) | Q(is_published=True))
            .exclude(owner_id__in=blocked_ids(self.request.user))
            .order_by("-created_at")
        )


class OrderSerializer(serializers.ModelSerializer):
    listing_title = serializers.CharField(source="listing.title", read_only=True)

    class Meta:
        model = Order
        fields = [
            "id",
            "listing",
            "listing_title",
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
        return Order.objects.filter(Q(buyer=self.request.user) | Q(seller=self.request.user)).order_by(
            "-created_at"
        )

    def create(self, request):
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
        return Response(OrderSerializer(order).data)


class GroupSerializer(OwnedSerializer):
    class Meta:
        model = Group
        fields = ["id", "owner", "name", "created_at"]
        read_only_fields = ["id", "owner", "created_at"]


class GroupViewSet(OwnedViewSet):
    serializer_class = GroupSerializer

    def get_queryset(self):
        return Group.objects.filter(memberships__user=self.request.user, memberships__accepted=True).order_by(
            "-created_at"
        )

    @transaction.atomic
    def perform_create(self, serializer):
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

    @action(detail=True, methods=["post"])
    def read(self, request, pk=None):
        n = self.get_object()
        n.read_at = timezone.now()
        n.save(update_fields=["read_at"])
        return Response(self.get_serializer(n).data)


class ReminderSerializer(OwnedSerializer):
    class Meta:
        model = Reminder
        fields = ["id", "title", "due_at", "delivered_at"]
        read_only_fields = ["id", "delivered_at"]

    def validate_due_at(self, value):
        if value <= timezone.now():
            raise ValidationError("Choose a future time.")
        return value


class ReminderViewSet(OwnedViewSet):
    serializer_class = ReminderSerializer
    owner_field = "user"

    def get_queryset(self):
        return Reminder.objects.filter(user=self.request.user).order_by("due_at")

    def perform_update(self, serializer):
        self.check_owner(serializer.instance)
        serializer.save(delivered_at=None)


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
