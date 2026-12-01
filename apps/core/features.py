"""Product APIs: explicit ownership and bounded lists; no unauthenticated writes."""

from datetime import timedelta
from decimal import Decimal
from uuid import uuid4

from django.contrib.auth import get_user_model
from django.db import transaction
from django.db.models import Count, DateTimeField, Exists, OuterRef, Q, Subquery, UUIDField
from django.db.models.functions import Coalesce, Substr
from django.shortcuts import get_object_or_404
from django.urls import reverse
from django.utils import timezone
from rest_framework import serializers, viewsets
from rest_framework.decorators import action
from rest_framework.exceptions import PermissionDenied, ValidationError
from rest_framework.pagination import PageNumberPagination
from rest_framework.parsers import MultiPartParser
from rest_framework.response import Response
from rest_framework.throttling import UserRateThrottle

from apps.businesses.models import Business
from apps.calls.models import Call
from apps.core.access import blocked_ids
from apps.core.branding import WORDS
from apps.core.media_validation import clean_photo, validate_recorded_wave
from apps.groups.media import delete_file, private_group_file
from apps.groups.messages import (
    copy_recording,
    direct_forward_source,
    filter_visible_group_messages,
    forward_to_person,
    notify_group_members,
    visible_group_messages,
)
from apps.groups.models import Group, GroupMessage, Membership
from apps.marketplace.models import Listing
from apps.marketplace.reputation import check_posting, reputation
from apps.moderation.cases import capture_evidence
from apps.moderation.models import Report
from apps.notifications.models import Notification, Reminder
from apps.orders.models import Order, SellerRating
from apps.profiles.family import communication_allowed, family_allows
from apps.profiles.permissions import can_call, can_message, can_view_profile, is_blocked_either_direction
from apps.profiles.serializers import PublicProfileSerializer
from apps.social.engagement import post_metrics, record_active, record_engagement
from apps.social.models import Bookmark, Comment, ContentMedia, Follow, Like, Post, Repost
from apps.social.playback import private_media_response
from apps.social.publishing import PublishSerializer, PublishViewMixin, validate_selected_contacts
from apps.social.realtime import publish_repost_change
from apps.social.visibility import visible_comments, visible_posts, visible_stories
from apps.stories.models import Story, StoryReaction, StoryView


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


class PostSerializer(PublishSerializer):
    creator = serializers.SerializerMethodField()
    like_count = serializers.IntegerField(source="likes.count", read_only=True)
    comment_count = serializers.SerializerMethodField()
    liked_by_me = serializers.SerializerMethodField()
    saved_by_me = serializers.SerializerMethodField()
    reposted_by_me = serializers.SerializerMethodField()
    repost_count = serializers.IntegerField(source="reposts.count", read_only=True)
    reposted_by = serializers.SerializerMethodField()

    def get_reposted_by(self, obj):
        user_id = getattr(obj, "feed_reposter", None)
        if user_id:
            user = type(obj.author).objects.filter(id=user_id, is_active=True).first()
            if user:
                return creator_data(user, self.context["request"])

    def get_reposted_by_me(self, obj):
        return obj.reposts.filter(user=self.context["request"].user).exists()

    def create(self, validated_data):
        media_ids = validated_data.pop("media_ids", [])
        post = super().create(validated_data)
        self.attach_media(post, media_ids)
        return post

    def get_creator(self, obj):
        return creator_data(obj.author, self.context["request"])

    def get_comment_count(self, obj):
        return visible_comments(obj, self.context["request"].user).count()

    def get_liked_by_me(self, obj):
        return obj.likes.filter(user=self.context["request"].user).exists()

    def get_saved_by_me(self, obj):
        if hasattr(obj, "saved_by_viewer"):
            return obj.saved_by_viewer
        return Bookmark.objects.filter(post=obj, user=self.context["request"].user).exists()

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
            "saved_by_me",
            "media",
            "media_ids",
            "allow_video_downloads",
            "allow_photo_downloads",
            "allow_card_exports",
            "publish_key",
            "reposted_by",
            "reposted_by_me",
            "repost_count",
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


class PostViewSet(PublishViewMixin, OwnedViewSet):
    serializer_class = PostSerializer
    owner_field = "author"

    def get_queryset(self):
        user = self.request.user
        saves = Bookmark.objects.filter(post=OuterRef("pk"), user=user)
        posts = (
            visible_posts(user)
            .select_related("author__profile")
            .prefetch_related("media")
            .annotate(saved_by_viewer=Exists(saves))
        )
        if self.action != "list":
            return posts
        media_kind = self.request.query_params.get("media")
        if media_kind in ("photo", "video"):
            posts = posts.filter(Exists(ContentMedia.objects.filter(post=OuterRef("pk"), kind=media_kind)))
        term = self.request.query_params.get("q", "").strip()
        if len(term) > 80:
            raise ValidationError({"q": "Use 80 characters or fewer."})
        if term:
            posts = posts.filter(body__icontains=term)
        profile = self.request.query_params.get("profile")
        mode = self.request.query_params.get("feed", "discover")
        if mode == "saved":
            return (
                posts.filter(saved_by_viewer=True)
                .annotate(saved_at=Subquery(saves.values("created_at")[:1]))
                .order_by("-saved_at", "-id")
            )
        if profile:
            ident = serializers.UUIDField().run_validation(profile)
            if ident in blocked_ids(user):
                return posts.none()
            reposters = Q(user_id=ident)
        else:
            follows = Follow.objects.filter(follower=user).values("author_id")
            reposters = Q(user=user) | Q(user_id__in=follows)
        reposts = (
            Repost.objects.filter(reposters, post=OuterRef("pk"), user__is_active=True)
            .exclude(user_id__in=blocked_ids(user))
            .order_by("-created_at", "-id")
        )
        posts = posts.annotate(
            feed_reposter=Subquery(reposts.values("user_id")[:1]),
            reposted_at=Subquery(reposts.values("created_at")[:1]),
        )
        if profile:
            if mode == "original":
                return posts.filter(author_id=ident).order_by("-created_at", "-id")
            if mode == "reposts":
                return posts.filter(feed_reposter=ident).order_by("-reposted_at", "-id")
            posts = posts.filter(Q(author_id=ident) | Q(feed_reposter=ident))
        elif mode == "following":
            posts = posts.filter(Q(author=user) | Q(author_id__in=follows) | Q(reposted_at__isnull=False))
        elif mode == "mine":
            posts = posts.filter(author=user)
        return posts.order_by(
            Coalesce("reposted_at", "created_at", output_field=DateTimeField()).desc(), "-id"
        )

    def list(self, request, *args, **kwargs):
        record_active(request.user)
        return super().list(request, *args, **kwargs)

    @action(detail=True, methods=["post", "delete"])
    @transaction.atomic
    def repost(self, request, pk=None):
        post = self.get_object()
        get_object_or_404(Post.objects.select_for_update(), pk=post.pk)
        post = self.get_object()
        if request.method == "POST":
            if post.author_id == request.user.pk or post.audience == "private":
                raise ValidationError(f"This {WORDS['echo']} cannot be redistributed.")
            _, changed = Repost.objects.get_or_create(post=post, user=request.user)
            if changed:
                Notification.objects.get_or_create(
                    user_id=post.author_id,
                    actor=request.user,
                    kind="repost",
                    target_type="post",
                    target_id=post.pk,
                    defaults={"text": f"Someone {WORDS['reEchoed']} your {WORDS['echo']}."},
                )
        else:
            changed, _ = Repost.objects.filter(post=post, user=request.user).delete()
        if changed:
            publish_repost_change(post.pk)
        return Response({"count": post.reposts.count()})

    @action(detail=True, methods=["get"], url_path="card")
    def card(self, request, pk=None):
        post = self.get_object()
        if not post.body.strip() or (post.author_id != request.user.pk and not post.allow_card_exports):
            raise PermissionDenied("This Echo cannot be exported as a card.")
        identity = creator_data(post.author, request)
        creator = {key: identity[key] for key in ("username", "display_name", "avatar_url")}
        return Response(
            {"id": str(post.pk), "body": post.body, "creator": creator, "created_at": post.created_at},
            headers={"Cache-Control": "private, no-store"},
        )

    @action(detail=True, methods=["post"])
    def activity(self, request, pk=None):
        post = self.get_object()
        event = serializers.ChoiceField(choices=["view", "share"]).run_validation(request.data.get("event"))
        seconds = serializers.IntegerField(min_value=0, max_value=90).run_validation(
            request.data.get("watch_seconds", 0)
        )
        if event == "share" and post.audience == "private":
            raise ValidationError(f"This {WORDS['echo']} cannot be shared.")
        record_engagement(post, request.user, event, seconds)
        return Response(status=204)

    @action(detail=True, methods=["get"])
    def insights(self, request, pk=None):
        post = self.get_object()
        self.check_owner(post)
        return Response(post_metrics(post))

    @action(detail=True, methods=["post", "delete"])
    def bookmark(self, request, pk=None):
        post = self.get_object()
        saved = request.method == "POST"
        if saved:
            Bookmark.objects.get_or_create(post=post, user=request.user)
        else:
            Bookmark.objects.filter(post=post, user=request.user).delete()
        return Response({"saved_by_me": saved}, headers={"Cache-Control": "private, no-store"})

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
        qs = visible_comments(post, request.user).select_related("author__profile").order_by("-created_at")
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


class StorySerializer(PublishSerializer):
    creator = serializers.SerializerMethodField()
    selected_ids = serializers.ListField(
        child=serializers.UUIDField(), max_length=100, required=False, write_only=True
    )
    selected_contacts_for_owner = serializers.SerializerMethodField()
    reacted_by_me = serializers.SerializerMethodField()

    def get_creator(self, obj):
        return creator_data(obj.owner, self.context["request"])

    def get_selected_contacts_for_owner(self, obj):
        if obj.owner_id == self.context["request"].user.id:
            return list(obj.selected_contacts.values_list("id", flat=True))
        return []

    def get_reacted_by_me(self, obj):
        return obj.reactions.filter(user=self.context["request"].user).exists()

    def validate(self, data):
        data = super().validate(data)
        users = data.get("selected_ids")
        audience = data.get("audience", getattr(self.instance, "audience", "contacts"))
        if users is not None:
            validate_selected_contacts(self.context["request"].user, users)
        if audience == "selected":
            has_users = (
                bool(users)
                if users is not None
                else (self.instance is not None and self.instance.selected_contacts.exists())
            )
            if not has_users:
                raise ValidationError({"selected_ids": "Select at least one contact."})
        elif users:
            raise ValidationError({"selected_ids": "Choose the selected contacts audience first."})
        return data

    def create(self, validated_data):
        ids = validated_data.pop("media_ids", [])
        selected = validated_data.pop("selected_ids", [])
        story = super().create(validated_data)
        story.selected_contacts.set(selected)
        self.attach_media(story, ids, story=True)
        return story

    def update(self, instance, validated_data):
        selected = validated_data.pop("selected_ids", None)
        story = super().update(instance, validated_data)
        if story.audience != "selected":
            story.selected_contacts.clear()
        elif selected is not None:
            story.selected_contacts.set(selected)
        return story

    class Meta:
        model = Story
        fields = [
            "id",
            "owner",
            "body",
            "audience",
            "expires_at",
            "created_at",
            "creator",
            "media",
            "media_ids",
            "allow_video_downloads",
            "allow_photo_downloads",
            "publish_key",
            "selected_ids",
            "selected_contacts_for_owner",
            "reacted_by_me",
        ]
        read_only_fields = ["id", "owner", "expires_at", "created_at"]


class StoryViewSet(PublishViewMixin, OwnedViewSet):
    serializer_class = StorySerializer

    def get_queryset(self):
        stories = visible_stories(self.request.user)
        if self.action == "list" and self.request.query_params.get("media") == "video":
            stories = stories.filter(media__kind="video")
        return (
            stories.select_related("owner__profile").prefetch_related("media").order_by("-created_at", "-id")
        )

    def perform_create(self, serializer):
        serializer.save(owner=self.request.user, expires_at=timezone.now() + timedelta(hours=24))

    @action(detail=True, methods=["post"])
    def view(self, request, pk=None):
        story = self.get_object()
        if story.owner_id != request.user.id:
            StoryView.objects.get_or_create(story=story, user=request.user)
        return Response(status=204)

    @action(detail=True, methods=["get"])
    def viewers(self, request, pk=None):
        story = self.get_object()
        self.check_owner(story)
        accounts = type(request.user).objects.filter(is_active=True).exclude(pk__in=blocked_ids(request.user))
        views = story.views.filter(user_id=OuterRef("pk"))
        likes = story.reactions.filter(user_id=OuterRef("pk"))
        people = (
            accounts.annotate(
                viewed_at=Subquery(views.values("created_at")[:1]),
                liked_at=Subquery(likes.values("created_at")[:1]),
            )
            .filter(Q(viewed_at__isnull=False) | Q(liked_at__isnull=False))
            .select_related("profile")
            .order_by(Coalesce("viewed_at", "liked_at").desc(), "id")
        )
        return self.get_paginated_response(
            [
                {
                    "person": creator_data(person, request),
                    "viewed_at": person.viewed_at or person.liked_at,
                    "liked": person.liked_at is not None,
                }
                for person in self.paginate_queryset(people)
            ]
        )

    @action(detail=True, methods=["post", "delete"])
    @transaction.atomic
    def react(self, request, pk=None):
        story = self.get_object()
        if request.user == story.owner:
            raise ValidationError("You cannot react to your own story.")
        if request.method == "POST":
            StoryView.objects.get_or_create(story=story, user=request.user)
            _, created = StoryReaction.objects.get_or_create(story=story, user=request.user)
            if created:
                Notification.objects.create(
                    user=story.owner,
                    kind="story_reaction",
                    text="Someone liked your status.",
                    target_type="story",
                    target_id=story.pk,
                )
        else:
            StoryReaction.objects.filter(story=story, user=request.user).delete()
        return Response(status=204)

    @action(detail=True, methods=["post"])
    @transaction.atomic
    def reply(self, request, pk=None):
        from apps.messaging.models import Conversation, Message, MessageStatus
        from apps.messaging.permissions import ensure_can_message
        from apps.messaging.realtime import broadcast_new_message
        from apps.messaging.serializers import MessageSerializer

        story = self.get_object()
        if request.user == story.owner:
            raise ValidationError("You cannot reply to your own story.")
        ensure_can_message(request.user.id, story.owner_id)
        body = serializers.CharField(max_length=1000).run_validation(request.data.get("body"))
        conversation = Conversation.get_or_create_direct(request.user.id, story.owner_id)
        message = Message.objects.create(
            conversation=conversation, sender=request.user, body=f"Story reply: {body}"
        )
        MessageStatus.objects.create(message=message, recipient_id=story.owner_id)
        Conversation.objects.filter(pk=conversation.pk).update(last_message_at=message.created_at)
        payload = MessageSerializer(message, context={"request": request}).data
        transaction.on_commit(lambda: broadcast_new_message(conversation, payload, exclude_user_id=None))
        return Response({"conversation_id": str(conversation.pk)}, status=201)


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
        items = MarketplaceAppeal.objects.filter(seller=request.user).order_by("-created_at")
        if "id" in request.query_params:
            ident = serializers.UUIDField().run_validation(request.query_params["id"])
            items = [get_object_or_404(items, pk=ident)]
        else:
            items = items[:20]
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
    def create(self, request, *args, **kwargs):
        key = request.data.get("submission_key")
        if key is None:
            return super().create(request, *args, **kwargs)
        key = serializers.UUIDField().run_validation(key)
        # Serialize submissions by this seller. Other sellers remain independent.
        get_user_model().objects.select_for_update().get(pk=request.user.pk)
        existing = Listing.objects.filter(owner=request.user, submission_key=key).first()
        if existing:
            if existing.is_hidden:
                raise ValidationError("This listing request is closed. Start a new listing.")
            return Response(self.get_serializer(existing).data, status=200)
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        self.perform_create(serializer, submission_key=key)
        return Response(serializer.data, status=201)

    @transaction.atomic
    def perform_create(self, serializer, **options):
        business = serializer.validated_data.get("business")
        check_posting(self.request.user, business.pk if business else None)
        serializer.save(owner=self.request.user, **options)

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

        from django.db.models import Case, F, FloatField, Value, When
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
                distance_km=Case(
                    When(
                        latitude__isnull=False,
                        longitude__isnull=False,
                        then=ACos(Least(Value(1.0), Greatest(Value(-1.0), angle))) * Value(6371.0),
                    ),
                    output_field=FloatField(),
                )
            )
            return qs.order_by(F("distance_km").asc(nulls_last=True), "-created_at", "id")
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
                user_id=order.seller_id,
                kind="order",
                text="You received a marketplace order.",
                target_type="order",
                target_id=order.pk,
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
                user_id=recipient,
                kind="order",
                text=f"Your marketplace order was {state}.",
                target_type="order",
                target_id=order.pk,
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
        Notification.objects.create(
            user_id=order.seller_id, kind="rating", text=notice, target_type="order", target_id=order.pk
        )
        return Response({"stars": stars}, status=201)


class GroupSerializer(OwnedSerializer):
    role = serializers.SerializerMethodField()
    avatar_url = serializers.SerializerMethodField()
    muted = serializers.BooleanField(source="viewer_muted", read_only=True, default=False)

    def get_role(self, group):
        user = self.context["request"].user
        if group.owner_id == user.id:
            return "owner"
        return "admin" if group.viewer_is_admin else "member"

    def get_avatar_url(self, group):
        if group.avatar:
            path = reverse("groups-avatar", args=[group.id])
            version = int(group.updated_at.timestamp() * 1000)
            return f"{path}?v={version}"
        return None

    class Meta:
        model = Group
        fields = [
            "id",
            "owner",
            "name",
            "created_at",
            "role",
            "avatar_url",
            "description",
            "admins_only_posting",
            "muted",
        ]
        read_only_fields = ["id", "owner", "created_at"]


class BirthdayGiftInput(serializers.Serializer):
    recipient = serializers.UUIDField()
    gift_id = serializers.UUIDField()
    client_id = serializers.UUIDField()
    expected_coins = serializers.IntegerField(min_value=1)
    expected_price = serializers.DecimalField(max_digits=14, decimal_places=2, min_value=Decimal("0.01"))


class GroupJoinThrottle(UserRateThrottle):
    scope = "group_link_join"
    rate = "20/hour"


class GroupListSerializer(GroupSerializer):
    last_message_at = serializers.DateTimeField(read_only=True)
    unread_count = serializers.IntegerField(read_only=True)
    last_message = serializers.SerializerMethodField()

    class Meta(GroupSerializer.Meta):
        fields = [*GroupSerializer.Meta.fields, "last_message_at", "unread_count", "last_message"]

    def get_last_message(self, group):
        if group.last_message_at is None:
            return None
        return {
            "body": group.last_message_preview,
            "message_type": "voice_note" if group.last_voice else "text",
            "creator": self.context["group_previews"].get(group.last_author_id),
        }


class GroupViewSet(OwnedViewSet):
    serializer_class = GroupSerializer

    def get_queryset(self):
        if not family_allows(self.request.user.id, "groups_allowed"):
            return Group.objects.none()
        memberships = Membership.objects.filter(
            group_id=OuterRef("pk"), user=self.request.user, accepted=True
        )
        groups = Group.objects.filter(Exists(memberships)).annotate(
            viewer_is_admin=Exists(memberships.filter(is_admin=True)),
            viewer_muted=Exists(memberships.filter(muted=True)),
        )
        if self.action != "list":
            return groups
        visible = filter_visible_group_messages(
            GroupMessage.objects.filter(group_id=OuterRef("pk")), self.request.user
        )
        latest = visible.order_by("-created_at", "-pk")
        notifications = Notification.objects.filter(
            user=self.request.user,
            kind__in=("group_chat", "mention"),
            target_type="group_message",
            target_id=OuterRef("pk"),
            read_at__isnull=True,
        )
        unread = (
            visible.filter(Exists(notifications))
            .order_by()
            .values("group_id")
            .annotate(total=Count("pk"))
            .values("total")
        )
        return groups.annotate(
            last_message_at=Subquery(latest.values("created_at")[:1]),
            last_author_id=Subquery(latest.values("author_id")[:1], output_field=UUIDField()),
            last_voice=Subquery(
                latest.annotate(file_hint=Substr("voice_file", 1, 1)).values("file_hint")[:1]
            ),
            last_message_preview=Subquery(
                latest.annotate(preview=Substr("body", 1, 160)).values("preview")[:1]
            ),
            unread_count=Coalesce(Subquery(unread), 0),
        ).order_by(Coalesce("last_message_at", "created_at").desc(), "id")

    def list(self, request, *args, **kwargs):
        page = self.paginate_queryset(self.filter_queryset(self.get_queryset()))
        identities = (
            type(request.user)
            .objects.select_related("profile")
            .filter(pk__in={group.last_author_id for group in page if group.last_author_id is not None})
        )
        previews = {
            user.pk: {
                key: value
                for key, value in creator_data(user, request).items()
                if key in {"display_name", "username"}
            }
            for user in identities
            if hasattr(user, "profile")
        }
        data = GroupListSerializer(
            page, many=True, context={**self.get_serializer_context(), "group_previews": previews}
        ).data
        return self.get_paginated_response(data)

    def require_admin(self, group):
        if group.owner_id != self.request.user.id and not group.viewer_is_admin:
            raise PermissionDenied("Only group admins can do this.")

    def check_owner(self, group):
        if self.action in {"update", "partial_update"}:
            self.require_admin(group)
        else:
            super().check_owner(group)

    @transaction.atomic
    def perform_create(self, serializer):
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
        if group.owner_id != request.user.id and not group.viewer_is_admin:
            qs = qs.filter(accepted=True)
        return self.get_paginated_response(
            [
                {
                    **creator_data(m.user, request),
                    "id": str(m.id),
                    "accepted": m.accepted,
                    "role": "owner" if m.user_id == group.owner_id else "admin" if m.is_admin else "member",
                }
                for m in self.paginate_queryset(qs)
            ]
        )

    @action(detail=True, methods=["post"])
    def invite(self, request, pk=None):
        group = self.get_object()
        self.require_admin(group)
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

    @action(detail=True, methods=["patch", "delete"], url_path="members/(?P<user_id>[^/.]+)")
    @transaction.atomic
    def remove_member(self, request, pk=None, user_id=None):
        group = self.get_object()
        target = serializers.UUIDField().run_validation(user_id)
        if target == group.owner_id:
            raise ValidationError("The group owner’s role cannot be changed here.")
        self.require_admin(group)
        membership = group.memberships.select_for_update().filter(user_id=target).first()
        if request.method == "PATCH":
            if membership is None or not membership.accepted:
                raise ValidationError("Choose a member who has joined this group.")
            make_admin = serializers.BooleanField().run_validation(request.data.get("is_admin"))
            if membership.is_admin and not make_admin and group.owner_id != request.user.id:
                raise PermissionDenied("Only the group owner can remove another admin’s role.")
            membership.is_admin = make_admin
            membership.save(update_fields=["is_admin"])
            return Response({"role": "admin" if membership.is_admin else "member"})
        if membership:
            if membership.is_admin and group.owner_id != request.user.id:
                raise PermissionDenied("Only the group owner can remove another admin.")
            membership.delete()
        return Response(status=204)

    @action(detail=True, methods=["get", "post", "delete"], parser_classes=[MultiPartParser])
    @transaction.atomic
    def avatar(self, request, pk=None):
        group = self.get_object()
        if request.method == "GET":
            return private_group_file(group.avatar, "image/jpeg", "group-photo.jpg")
        self.require_admin(group)
        old_avatar = Group.objects.select_for_update().get(pk=group.pk).avatar
        if request.method == "POST":
            upload = request.FILES.get("avatar")
            if not upload or upload.size > 5 * 1024 * 1024:
                raise ValidationError("Choose a group photo under 5 MB.")
            try:
                group.avatar = clean_photo(upload, max_dimension=512)
            except (ValueError, OSError, SyntaxError):
                raise ValidationError("Choose a valid group photo.") from None
        else:
            group.avatar = ""
        group.save(update_fields=["avatar", "updated_at"])
        transaction.on_commit(lambda: delete_file(old_avatar))
        return Response(self.get_serializer(group).data)

    @action(detail=True, methods=["get", "post", "delete"], url_path="invite-link")
    @transaction.atomic
    def invite_link(self, request, pk=None):
        group = self.get_object()
        self.require_admin(group)
        group = self.get_queryset().select_for_update().get(pk=group.pk)
        if request.method == "POST":
            group.invite_token = uuid4()
            group.invite_expires_at = timezone.now() + timedelta(days=7)
            group.save(update_fields=["invite_token", "invite_expires_at"])
        elif request.method == "DELETE":
            group.invite_token = group.invite_expires_at = None
            group.save(update_fields=["invite_token", "invite_expires_at"])
        active = bool(
            group.invite_token and group.invite_expires_at and group.invite_expires_at > timezone.now()
        )
        return Response(
            {
                "token": str(group.invite_token) if active else None,
                "expires_at": group.invite_expires_at if active else None,
            },
            headers={"Cache-Control": "no-store"},
        )

    @action(detail=False, methods=["post"], url_path="join-link", throttle_classes=[GroupJoinThrottle])
    @transaction.atomic
    def join_link(self, request):
        if not family_allows(request.user.id, "groups_allowed"):
            raise PermissionDenied("Group access is restricted by your family settings.")
        token = serializers.UUIDField().run_validation(request.data.get("token"))
        group = get_object_or_404(
            Group.objects.select_for_update().exclude(owner_id__in=blocked_ids(request.user)),
            invite_token=token,
            invite_expires_at__gt=timezone.now(),
            owner__is_active=True,
        )
        if not communication_allowed(request.user.id, group.owner_id):
            raise PermissionDenied("Group access is restricted by your family settings.")
        membership, created = Membership.objects.get_or_create(
            group=group, user=request.user, defaults={"accepted": True}
        )
        if not created and not membership.accepted:
            membership.accepted = True
            membership.save(update_fields=["accepted"])
        group.viewer_is_admin = membership.is_admin
        return Response(self.get_serializer(group).data)

    @action(detail=True, methods=["patch"])
    def preferences(self, request, pk=None):
        group = self.get_object()
        muted = serializers.BooleanField().run_validation(request.data.get("muted"))
        group.memberships.filter(user=request.user, accepted=True).update(muted=muted)
        return Response({"muted": muted})

    @action(detail=True, methods=["post"], url_path="messages/read")
    def read_messages(self, request, pk=None):
        from apps.notifications.realtime import mark_inbox_read

        group = self.get_object()
        ids = serializers.ListField(child=serializers.UUIDField(), max_length=100).run_validation(
            request.data.get("message_ids")
        )
        matches = visible_group_messages(group, request.user).filter(pk__in=ids)
        count = mark_inbox_read(
            request.user.pk, target_type="group_message", target_id__in=matches.values("pk")
        )
        return Response({"marked_read": count})

    @action(detail=True, methods=["post"], url_path="messages/forward")
    def receive_forward(self, request, pk=None):
        group = self.get_object()
        source_id = serializers.UUIDField().run_validation(request.data.get("source_id"))
        source_kind = serializers.ChoiceField(choices=["direct", "group"]).run_validation(
            request.data.get("source_kind")
        )
        if source_kind == "group":
            source_group_id = serializers.UUIDField().run_validation(request.data.get("source_group"))
            source_group = get_object_or_404(self.get_queryset(), pk=source_group_id)
            source = get_object_or_404(visible_group_messages(source_group, request.user), pk=source_id)
            body, voice, duration, content_type = (
                source.body,
                source.voice_file,
                source.duration_seconds,
                source.voice_content_type,
            )
        else:
            body, attachment = direct_forward_source(request.user, source_id)
            voice = attachment.file if attachment else None
            duration = attachment.duration_seconds if attachment else None
            content_type = attachment.content_type if attachment else "audio/wav"
        return self.save_message(
            request,
            group,
            body=body,
            duration=duration,
            voice_source=voice,
            forwarded=True,
            voice_content_type=content_type,
        )

    @action(detail=True, methods=["post"], url_path="messages/(?P<message_id>[^/.]+)/forward")
    @transaction.atomic
    def forward_to_chat(self, request, pk=None, message_id=None):
        group = self.get_object()
        ident = serializers.UUIDField().run_validation(message_id)
        source = get_object_or_404(visible_group_messages(group, request.user), pk=ident)
        recipient = serializers.UUIDField().run_validation(request.data.get("recipient_user_id"))
        return Response(forward_to_person(request, source, recipient), status=201)

    @action(detail=True, methods=["delete"], url_path="messages/(?P<message_id>[0-9a-fA-F-]{36})")
    @transaction.atomic
    def remove_message(self, request, pk=None, message_id=None):
        from apps.notifications.realtime import mark_inbox_read

        group = self.get_object()
        ident = serializers.UUIDField().run_validation(message_id)
        message = get_object_or_404(visible_group_messages(group, request.user), pk=ident)
        if message.author_id != request.user.pk:
            self.require_admin(group)
        affected = list(
            Notification.objects.filter(target_type="group_message", target_id=ident).values_list(
                "user_id", flat=True
            )
        )
        for user_id in affected:
            mark_inbox_read(user_id, target_type="group_message", target_id=ident)
        message.delete()
        return Response(status=204)

    def message_data(self, message, request):
        data = {
            "id": str(message.id),
            "author": str(message.author_id),
            "body": message.body,
            "is_mine": message.author_id == request.user.pk,
            "is_forwarded": message.is_forwarded,
            "created_at": message.created_at,
            "creator": creator_data(message.author, request),
        }
        if message.birthday_for_id and message.birthday_for_id not in blocked_ids(request.user):
            data["birthday_for"] = str(message.birthday_for_id)
        if message.voice_file:
            data.update(
                message_type="voice_note",
                attachment={
                    "id": str(message.id),
                    "conversation_id": str(message.group_id),
                    "file_url": reverse("groups-voice-file", args=[message.group_id, message.id]),
                    "file_name": "Voice message",
                    "content_type": message.voice_content_type,
                    "duration_seconds": message.duration_seconds,
                },
            )
        return data

    def save_message(
        self,
        request,
        group,
        *,
        body="",
        voice=None,
        duration=None,
        voice_source=None,
        forwarded=False,
        voice_content_type="audio/wav",
        birthday_for=None,
    ):
        client_id = serializers.UUIDField(allow_null=True).run_validation(request.data.get("client_id"))
        with transaction.atomic():
            group = Group.objects.select_for_update().get(pk=group.pk)
            membership = group.memberships.filter(user=request.user, accepted=True).first()
            if not membership:
                raise PermissionDenied()
            if group.admins_only_posting and group.owner_id != request.user.pk and not membership.is_admin:
                raise PermissionDenied("Only group admins can send messages in this group.")
            if client_id:
                existing = group.messages.filter(author=request.user, client_id=client_id).first()
                if existing:
                    if (
                        existing.body != body
                        or existing.is_forwarded != forwarded
                        or existing.birthday_for_id != birthday_for
                        or bool(existing.voice_file) != bool(voice or voice_source)
                    ):
                        raise ValidationError("This message ID is already in use.")
                    return Response(self.message_data(existing, request))
            msg = GroupMessage(
                group=group,
                author=request.user,
                client_id=client_id,
                body=body,
                voice_file=voice or "",
                duration_seconds=duration,
                is_forwarded=forwarded,
                voice_content_type=voice_content_type,
                birthday_for_id=birthday_for,
            )
            try:
                if voice_source:
                    copy_recording(voice_source, msg.voice_file, voice_content_type)
                msg.save()
                notify_group_members(msg)
            except Exception:
                if msg.voice_file and msg.voice_file._committed:
                    delete_file(msg.voice_file)
                raise
        return Response(self.message_data(msg, request), status=201)

    @action(detail=True, methods=["get"])
    def birthdays(self, request, pk=None):
        from apps.gifts.birthdays import catalogue
        from apps.notifications.birthdays import TEMPLATES, group_birthdays

        group = self.get_object()
        birthdays = (
            group_birthdays(group, request.user).select_related("user__profile").order_by("user_id")[:30]
        )
        language = "fr" if request.query_params.get("language") == "fr" else "en"
        return Response(
            {
                "results": [
                    {
                        "user_id": str(item.user_id),
                        "display_name": item.user.profile.display_name,
                        "username": item.user.profile.username,
                        "templates": {
                            key: variants[language].format(name=item.user.profile.username)
                            for key, variants in TEMPLATES.items()
                        },
                    }
                    for item in birthdays
                ],
                "gifts_available": bool(birthdays) and catalogue(request.user).exists(),
                "can_post": not group.admins_only_posting
                or group.viewer_is_admin
                or group.owner_id == request.user.pk,
            }
        )

    @action(detail=True, methods=["post"], url_path="birthday-wishes")
    @transaction.atomic
    def birthday_wishes(self, request, pk=None):
        from apps.notifications.birthdays import TEMPLATES, group_birthdays

        group = self.get_object()
        serializers.UUIDField().run_validation(request.data.get("client_id"))
        recipient = serializers.UUIDField().run_validation(request.data.get("recipient"))
        template = serializers.ChoiceField(choices=list(TEMPLATES)).run_validation(
            request.data.get("template")
        )
        language = serializers.ChoiceField(choices=["en", "fr"]).run_validation(request.data.get("language"))
        item = get_object_or_404(
            group_birthdays(group, request.user)
            .select_related("user__profile")
            .select_for_update(of=("self",)),
            user_id=recipient,
        )
        if item.user_id == request.user.pk:
            raise ValidationError("Choose another member's birthday to celebrate.")
        body = TEMPLATES[template][language].format(name=item.user.profile.username)
        return self.save_message(request, group, body=body, birthday_for=recipient)

    @action(detail=True, methods=["get", "post"], url_path="birthday-gifts")
    def birthday_gifts(self, request, pk=None):
        from apps.gifts.birthdays import catalogue, receipt_total, send

        group = self.get_object()
        if request.method == "GET":
            return self.get_paginated_response(
                [
                    {
                        "id": gift.pk,
                        "name": gift.name,
                        "coin_cost": gift.coin_cost,
                        "price": str(gift.price),
                        "currency": gift.currency.code,
                    }
                    for gift in self.paginate_queryset(catalogue(request.user))
                ]
            )
        data = BirthdayGiftInput(data=request.data)
        data.is_valid(raise_exception=True)
        receipt, created = send(user=request.user, group=group, **data.validated_data)
        return Response(
            {
                "id": receipt.pk,
                "total": str(receipt_total(receipt)),
                "recipient_share": str(receipt.transfer.amount),
            },
            status=201 if created else 200,
        )

    @action(detail=True, methods=["get", "post"])
    def messages(self, request, pk=None):
        group = self.get_object()
        if request.method == "POST":
            body = serializers.CharField(max_length=4000).run_validation(request.data.get("body"))
            return self.save_message(request, group, body=body)
        qs = (
            visible_group_messages(group, request.user)
            .select_related("author__profile")
            .order_by("-created_at", "-id")
        )
        if request.query_params.get("media") == "voice":
            qs = qs.exclude(voice_file="")
        if "focus" in request.query_params:
            from apps.messaging.history import focused_messages

            page = focused_messages(qs, request.query_params["focus"])
            return Response({"results": [self.message_data(m, request) for m in page], "next": None})
        page = self.paginate_queryset(qs)
        if request.query_params.get("chronological") == "true":
            page = reversed(page)
        return self.get_paginated_response([self.message_data(m, request) for m in page])

    @action(detail=True, methods=["post"], url_path="messages/attachment", parser_classes=[MultiPartParser])
    def voice_message(self, request, pk=None):
        group = self.get_object()
        voice = request.FILES.get("file")
        if not voice or voice.size > 2 * 1024 * 1024:
            raise ValidationError("Choose a voice recording under 2 MB.")
        try:
            duration = validate_recorded_wave(voice)
        except ValueError as exc:
            raise ValidationError(str(exc)) from None
        voice.name = "voice-message.wav"
        voice.content_type = "audio/wav"
        return self.save_message(request, group, voice=voice, duration=duration)

    @action(detail=True, methods=["get"], url_path="messages/(?P<message_id>[^/.]+)/voice")
    def voice_file(self, request, pk=None, message_id=None):
        group = self.get_object()
        message_id = serializers.UUIDField().run_validation(message_id)
        message = get_object_or_404(
            visible_group_messages(group, request.user),
            pk=message_id,
        )
        return private_media_response(
            request, message.voice_file, message.voice_content_type, "voice-message"
        )


class NotificationSerializer(serializers.ModelSerializer):
    text = serializers.SerializerMethodField()

    actor_profile = serializers.SerializerMethodField()

    def _visible_actor(self, item):
        user = self.context["request"].user
        if "blocked" not in self.context:
            self.context["blocked"] = blocked_ids(user)
        actor = item.actor
        if actor and actor.is_active and actor.pk not in self.context["blocked"]:
            profile = getattr(actor, "profile", None)
            if profile and (item.kind == "group_birthday" or can_view_profile(user.pk, profile)):
                return profile
        return None

    def get_actor_profile(self, item):
        profile = self._visible_actor(item)
        if profile:
            identity = PublicProfileSerializer(profile, context=self.context).data
            return {field: identity[field] for field in ("user_id", "display_name", "username", "avatar_url")}
        return None

    def get_text(self, item):
        if item.kind != "repost":
            return item.text
        profile = self._visible_actor(item)
        if profile:
            return (
                f"{profile.display_name or '@' + profile.username} {WORDS['reEchoed']} your {WORDS['echo']}."
            )
        return f"Someone {WORDS['reEchoed']} your {WORDS['echo']}."

    class Meta:
        model = Notification
        fields = ["id", "kind", "text", "read_at", "created_at", "target_type", "target_id", "actor_profile"]
        read_only_fields = fields


class NotificationViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = NotificationSerializer
    pagination_class = Pages

    categories = {
        "likes": ("story_reaction", "like"),
        "comments": ("comment",),
        "reechoes": ("repost", "repost_milestone"),
        "followers": ("follow",),
        "mentions": ("mention",),
        "messages": ("chat", "group_chat"),
    }

    def get_queryset(self):
        from apps.notifications.birthdays import deliver_for, eligible_notifications

        if self.action in {"list", "unread"}:
            deliver_for(self.request.user)
        items = eligible_notifications(
            Notification.objects.filter(user=self.request.user).select_related("actor__profile"),
            self.request.user,
        )
        if self.action == "list":
            category = self.request.query_params.get("category")
            if category == "system":
                items = items.exclude(kind__in=[kind for group in self.categories.values() for kind in group])
            elif category in self.categories:
                items = items.filter(kind__in=self.categories[category])
        return items.order_by("-created_at", "-id")

    @action(detail=True, methods=["get"])
    def destination(self, request, pk=None):
        from apps.notifications.targets import notification_target

        n = self.get_object()
        return Response({"target": notification_target(request.user, n.target_type, n.target_id)})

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
        from apps.notifications.realtime import mark_inbox_read
        from apps.notifications.targets import notification_target

        changed = mark_inbox_read(request.user.pk, pk=n.pk)
        n.refresh_from_db(fields=["read_at"])
        data = {**self.get_serializer(n).data, "marked_read": bool(changed)}
        if request.data.get("open") is True:
            data["target"] = notification_target(request.user, n.target_type, n.target_id)
        return Response(data)

    @action(detail=False, methods=["post"], url_path="read-all")
    def read_all(self, request):
        from apps.notifications.realtime import mark_inbox_read

        return Response({"marked_read": mark_inbox_read(request.user.pk)})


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
        reminders = Reminder.objects.filter(user=self.request.user)
        if self.action == "list":
            state = self.request.query_params.get("state")
            if state == "completed":
                return reminders.filter(completed_at__isnull=False).order_by("-completed_at", "-id")
            if state == "active":
                reminders = reminders.filter(completed_at__isnull=True)
        return reminders.order_by("due_at", "id")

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
        fields = ["id", "target_type", "target_id", "category", "reason", "status", "created_at"]
        read_only_fields = ["id", "status", "created_at"]


class ReportViewSet(viewsets.ReadOnlyModelViewSet):
    serializer_class = ReportSerializer
    pagination_class = Pages

    def get_queryset(self):
        return Report.objects.filter(reporter=self.request.user).order_by("-created_at")

    @transaction.atomic
    def create(self, request):
        type(request.user).objects.select_for_update().get(pk=request.user.pk)
        s = self.get_serializer(data=request.data)
        s.is_valid(raise_exception=True)
        kind = s.validated_data["target_type"]
        ident = s.validated_data["target_id"]
        evidence = capture_evidence(request.user, kind, ident)
        existing = (
            self.get_queryset()
            .filter(target_type=kind, target_id=ident, status__in=["open", "reviewing"])
            .first()
        )
        if existing:
            return Response(self.get_serializer(existing).data)
        s.save(reporter=request.user, evidence=evidence)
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
