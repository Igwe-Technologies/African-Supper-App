"""API views for apps.profiles (Sprint 3 / Epic 3).

See /docs/api.md for the full endpoint list and /docs/security.md for
the privacy-enforcement approach (row-level checks here, not just
`permission_classes`, per architecture.md's IDOR-avoidance guidance).
"""

from django.contrib.auth import get_user_model
from django.db import IntegrityError, transaction
from django.db.models import Q
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework import serializers, status
from rest_framework.parsers import FormParser, MultiPartParser
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.throttling import UserRateThrottle
from rest_framework.views import APIView

from apps.authentication.identity import PhoneField
from apps.authentication.permissions import IsAccountActive
from apps.core.access import blocked_ids

from .models import BlockedUser, Profile
from .permissions import can_message, can_view_profile
from .serializers import (
    BlockedUserSerializer,
    BlockUserRequestSerializer,
    MyProfileSerializer,
    MyProfileUpdateSerializer,
    PublicProfileSerializer,
    SearchResultSerializer,
    UsernameUpdateSerializer,
)
from .throttling import SearchThrottle

User = get_user_model()


def _get_or_create_profile(user):
    # Defense-in-depth: the post_save signal creates this on registration,
    # but any user created before/without that signal (e.g. via
    # createsuperuser in a shell) should still get a working profile
    # lazily rather than raising 500s across every profiles endpoint.
    profile, _ = Profile.objects.get_or_create(
        user=user,
        defaults={"country_id": user.country_id},
    )
    if not profile.username:
        from .utils import generate_unique_username

        profile.username = generate_unique_username(user.phone_number)
        profile.save(update_fields=["username"])
    return profile


class MeProfileView(APIView):
    """GET/PATCH /profiles/me/ - the authenticated user's own full,
    unmasked profile.
    """

    permission_classes = [IsAuthenticated, IsAccountActive]

    def get(self, request):
        profile = _get_or_create_profile(request.user)
        serializer = MyProfileSerializer(profile, context={"request": request})
        return Response(serializer.data)

    def patch(self, request):
        profile = _get_or_create_profile(request.user)
        serializer = MyProfileUpdateSerializer(profile, data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)
        try:
            with transaction.atomic():
                serializer.save()
        except IntegrityError:
            if "username" not in serializer.validated_data:
                raise
            return Response({"username": ["This username is already taken."]}, status=400)
        out = MyProfileSerializer(profile, context={"request": request})
        return Response(out.data)


class UsernameView(APIView):
    """PUT /profiles/me/username/ - change username (own dedicated
    endpoint since it needs uniqueness validation independent of the
    rest of the profile PATCH payload).
    """

    permission_classes = [IsAuthenticated, IsAccountActive]

    def put(self, request):
        profile = _get_or_create_profile(request.user)
        serializer = UsernameUpdateSerializer(data=request.data, context={"current_profile_id": profile.id})
        serializer.is_valid(raise_exception=True)
        profile.username = serializer.validated_data["username"]
        profile.save(update_fields=["username"])
        out = MyProfileSerializer(profile, context={"request": request})
        return Response(out.data)


class UsernameAvailabilityView(APIView):
    """GET /profiles/username-available/?username=foo - lets the client
    check availability before submitting, for responsive form UX.
    """

    permission_classes = [IsAuthenticated, IsAccountActive]

    def get(self, request):
        raw = request.query_params.get("username", "")
        from .models import USERNAME_RE
        from .utils import normalize_username

        normalized = normalize_username(raw)
        if not USERNAME_RE.match(normalized):
            return Response({"available": False, "reason": "invalid_format"})
        exists = Profile.objects.filter(username=normalized).exclude(user_id=request.user.id).exists()
        return Response({"available": not exists, "username": normalized})


class AvatarView(APIView):
    """POST /profiles/me/avatar/ (multipart, field name "avatar") and
    DELETE /profiles/me/avatar/ to remove it.
    """

    permission_classes = [IsAuthenticated, IsAccountActive]
    parser_classes = [MultiPartParser, FormParser]

    MAX_BYTES = 5 * 1024 * 1024  # 5 MB
    ALLOWED_CONTENT_TYPES = {"image/jpeg", "image/png", "image/webp"}

    def post(self, request):
        profile = _get_or_create_profile(request.user)
        file_obj = request.FILES.get("avatar")
        if not file_obj:
            return Response(
                {"detail": "No file uploaded.", "code": "avatar_missing"},
                status=status.HTTP_400_BAD_REQUEST,
            )
        if file_obj.size > self.MAX_BYTES:
            return Response(
                {"detail": "Image is too large (max 5MB).", "code": "avatar_too_large"},
                status=status.HTTP_400_BAD_REQUEST,
            )
        content_type = getattr(file_obj, "content_type", None)
        if content_type not in self.ALLOWED_CONTENT_TYPES:
            return Response(
                {
                    "detail": "Unsupported image format. Use JPEG, PNG, or WebP.",
                    "code": "avatar_invalid_type",
                },
                status=status.HTTP_400_BAD_REQUEST,
            )

        try:
            from apps.core.media_validation import clean_photo

            file_obj = clean_photo(file_obj, max_dimension=800)
        except Exception:
            return Response({"detail": "Invalid image."}, status=400)
        if profile.avatar:
            profile.avatar.delete(save=False)
        profile.avatar = file_obj
        profile.save(update_fields=["avatar", "updated_at"])
        out = MyProfileSerializer(profile, context={"request": request})
        return Response(out.data)

    def delete(self, request):
        profile = _get_or_create_profile(request.user)
        if profile.avatar:
            profile.avatar.delete(save=False)
            profile.avatar = None
            profile.save(update_fields=["avatar", "updated_at"])
        out = MyProfileSerializer(profile, context={"request": request})
        return Response(out.data)


class PresenceView(APIView):
    """POST /profiles/me/presence/ - lightweight "I'm online" heartbeat
    the client calls periodically/on-foreground. A dedicated endpoint
    (rather than inferring presence from every request) keeps the
    online/last_seen semantics explicit and testable, and avoids
    "touching" presence on background/passive requests.
    """

    permission_classes = [IsAuthenticated, IsAccountActive]

    def post(self, request):
        profile = _get_or_create_profile(request.user)
        profile.is_online = True
        profile.last_seen_at = timezone.now()
        profile.save(update_fields=["is_online", "last_seen_at"])
        return Response({"is_online": True, "last_seen_at": profile.last_seen_at})

    def delete(self, request):
        """Explicit "going offline" signal (e.g. app backgrounded/closed)."""
        profile = _get_or_create_profile(request.user)
        profile.is_online = False
        profile.last_seen_at = timezone.now()
        profile.save(update_fields=["is_online", "last_seen_at"])
        return Response({"is_online": False, "last_seen_at": profile.last_seen_at})


class PublicProfileByIdView(APIView):
    """GET /profiles/{user_id}/ - another user's profile, privacy-masked."""

    permission_classes = [IsAuthenticated, IsAccountActive]

    def get(self, request, user_id):
        profile = get_object_or_404(Profile, user_id=user_id)
        serializer = PublicProfileSerializer(profile, context={"request": request})
        data = dict(serializer.data)
        if can_view_profile(request.user.id, profile):
            from apps.social.models import Follow
            from apps.social.visibility import visible_posts

            data["counts"] = {
                "echoes": visible_posts(request.user).filter(author_id=user_id).count(),
                "followers": Follow.objects.filter(author_id=user_id, follower__is_active=True).count(),
                "following": Follow.objects.filter(follower_id=user_id, author__is_active=True).count(),
            }
        return Response(data, headers={"Cache-Control": "private, no-store"})


class PublicProfileByUsernameView(APIView):
    """GET /profiles/username/{username}/ - the "discoverable through
    username" lookup required by the sprint brief, independent of
    knowing the user's UUID.
    """

    permission_classes = [IsAuthenticated, IsAccountActive]

    def get(self, request, username):
        from .utils import normalize_username

        profile = get_object_or_404(Profile, username=normalize_username(username))
        serializer = PublicProfileSerializer(profile, context={"request": request})
        return Response(serializer.data)


class SearchView(APIView):
    """GET /profiles/search/?q=<username-or-name> - username-prefix +
    display-name-substring search, capped at 20 results per the API
    architecture's "never return unbounded lists" principle (search
    result sets are typically small/exploratory, so a plain cap is
    simpler here than full pagination).

    Blocked users (either direction) are excluded from results so a
    blocked user can't rediscover someone via search after being
    blocked.
    """

    permission_classes = [IsAuthenticated, IsAccountActive]
    throttle_classes = [SearchThrottle]

    MAX_RESULTS = 20

    def get(self, request):
        query = request.query_params.get("q", "").strip()
        if len(query) < 2:
            return Response(
                {"detail": "Search query must be at least 2 characters.", "code": "query_too_short"},
                status=status.HTTP_400_BAD_REQUEST,
            )

        if query.startswith(("+", "00")):
            phone = PhoneField(max_length=32).run_validation(query)
            matches = phone_matches(request, {phone})
            return Response(
                {"results": matches, "count": len(matches)}, headers={"Cache-Control": "no-store"}
            )

        normalized = query.lower().lstrip("@")
        if len(normalized) < 2:
            return Response({"detail": "Enter at least two username characters."}, status=400)
        qs = (
            Profile.objects.filter(
                Q(username__istartswith=normalized) | Q(display_name__icontains=normalized),
                user__is_active=True,
            )
            .exclude(user_id=request.user.id)
            .exclude(user_id__in=blocked_ids(request.user))
            .select_related("user")
            .order_by("username")[: self.MAX_RESULTS]
        )
        serializer = SearchResultSerializer(qs, many=True, context={"request": request})
        return Response({"results": serializer.data, "count": len(serializer.data)})


def phone_matches(request, numbers):
    profiles = (
        Profile.objects.filter(
            user__phone_number__in=numbers,
            user__is_active=True,
            discoverable_by_phone=True,
        )
        .exclude(user_id=request.user.id)
        .exclude(user_id__in=blocked_ids(request.user))
        .select_related("user")
        .order_by("username")
    )
    matches = []
    for profile in profiles:
        if can_message(request.user.id, profile):
            match = SearchResultSerializer(profile, context={"request": request}).data
            if not can_view_profile(request.user.id, profile):
                match["avatar_url"] = None
            matches.append(match)
    return matches


class AddressBookThrottle(UserRateThrottle):
    scope = "address_book_match"
    rate = "15/hour"


class AddressBookMatchesView(APIView):
    permission_classes = [IsAuthenticated, IsAccountActive]
    throttle_classes = [AddressBookThrottle]

    def post(self, request):
        # Exact comparison only. Names and other fields from the address book are never needed.
        numbers = serializers.ListField(child=PhoneField(max_length=20), max_length=150).run_validation(
            request.data.get("phone_numbers")
        )
        matches = phone_matches(request, set(numbers))
        return Response({"results": matches}, headers={"Cache-Control": "no-store"})


class BlockedUserListView(APIView):
    """GET /profiles/blocked/ - users I have blocked."""

    permission_classes = [IsAuthenticated, IsAccountActive]

    def get(self, request):
        qs = BlockedUser.objects.filter(blocker=request.user).select_related("blocked", "blocked__profile")
        serializer = BlockedUserSerializer(qs, many=True)
        return Response(serializer.data)


class BlockUserView(APIView):
    """POST /profiles/block/ {user_id} - block a user.

    Blocking also removes any existing Contact relationship the blocker
    has toward the blocked user, since a block is a strictly stronger
    signal than a stale contact-list entry (see apps.contacts.models).
    """

    permission_classes = [IsAuthenticated, IsAccountActive]

    def post(self, request):
        serializer = BlockUserRequestSerializer(data=request.data, context={"request": request})
        serializer.is_valid(raise_exception=True)
        blocked_id = serializer.validated_data["user_id"]

        BlockedUser.objects.get_or_create(blocker=request.user, blocked_id=blocked_id)

        from apps.contacts.models import Contact

        Contact.objects.filter(owner=request.user, contact_user_id=blocked_id).delete()

        return Response(status=status.HTTP_204_NO_CONTENT)


class UnblockUserView(APIView):
    """DELETE /profiles/block/{user_id}/ - unblock a user."""

    permission_classes = [IsAuthenticated, IsAccountActive]

    def delete(self, request, user_id):
        deleted, _ = BlockedUser.objects.filter(blocker=request.user, blocked_id=user_id).delete()
        if not deleted:
            return Response(
                {"detail": "This user is not blocked.", "code": "not_blocked"},
                status=status.HTTP_404_NOT_FOUND,
            )
        return Response(status=status.HTTP_204_NO_CONTENT)


class PrivacySettingsView(APIView):
    """GET/PATCH /profiles/me/privacy/ - a focused sub-resource for just
    the four privacy fields, so the dedicated Flutter "Privacy settings"
    screen doesn't need to round-trip the entire profile payload.
    """

    permission_classes = [IsAuthenticated, IsAccountActive]

    FIELDS = [
        "discoverable_by_phone",
        "allow_followers",
        "profile_visibility",
        "status_visibility",
        "message_permission",
        "call_permission",
    ]

    def get(self, request):
        profile = _get_or_create_profile(request.user)
        return Response({field: getattr(profile, field) for field in self.FIELDS})

    def patch(self, request):
        profile = _get_or_create_profile(request.user)
        serializer = MyProfileUpdateSerializer(
            profile,
            data={k: v for k, v in request.data.items() if k in self.FIELDS},
            partial=True,
        )
        serializer.is_valid(raise_exception=True)
        serializer.save()
        return Response({field: getattr(profile, field) for field in self.FIELDS})
