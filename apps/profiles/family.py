from django.contrib.auth import get_user_model
from django.db import IntegrityError, transaction
from django.db.models import Q
from django.shortcuts import get_object_or_404
from rest_framework import serializers, viewsets
from rest_framework.decorators import action
from rest_framework.exceptions import PermissionDenied, ValidationError
from rest_framework.response import Response

from .models import FamilyLink, Profile


def family_allows(user_id, feature):
    link = FamilyLink.objects.filter(child_id=user_id, accepted=True).first()
    return not link or getattr(link, feature)


def communication_allowed(a, b):
    from apps.contacts.models import Contact

    for child, other in [(a, b), (b, a)]:
        link = FamilyLink.objects.filter(child_id=child, accepted=True, contacts_only=True).first()
        if (
            link
            and not Contact.objects.filter(owner_id=child, contact_user_id=other, is_blocked=False).exists()
        ):
            return False
    return True


class FamilySerializer(serializers.ModelSerializer):
    guardian_name = serializers.CharField(source="guardian.profile.display_name", read_only=True)
    child_name = serializers.CharField(source="child.profile.display_name", read_only=True)

    class Meta:
        model = FamilyLink
        fields = [
            "id",
            "guardian",
            "child",
            "guardian_name",
            "child_name",
            "accepted",
            "contacts_only",
            "groups_allowed",
            "purchases_allowed",
        ]
        read_only_fields = ["id", "guardian", "child", "guardian_name", "child_name", "accepted"]


class FamilyViewSet(viewsets.ModelViewSet):
    serializer_class = FamilySerializer
    http_method_names = ["get", "post", "patch", "delete", "head", "options"]

    def get_queryset(self):
        return (
            FamilyLink.objects.filter(Q(guardian=self.request.user) | Q(child=self.request.user))
            .select_related("guardian__profile", "child__profile")
            .order_by("-created_at")
        )

    def create(self, request):
        from .permissions import is_blocked_either_direction

        username = request.data.get("username", "")
        if not isinstance(username, str) or not username.strip():
            raise ValidationError("Enter the child’s username.")
        child = get_object_or_404(Profile, username=username.strip().lower(), user__is_active=True).user
        if child.id == request.user.id or is_blocked_either_direction(child.id, request.user.id):
            raise ValidationError("This link is unavailable.")
        # Lock both identities in a stable order so reciprocal invitations cannot race.
        try:
            with transaction.atomic():
                list(
                    get_user_model()
                    .objects.select_for_update()
                    .filter(pk__in=[child.id, request.user.id])
                    .order_by("id")
                )
                if FamilyLink.objects.filter(Q(child=request.user) | Q(guardian=child)).exists():
                    raise ValidationError("Conflicting family role. Resolve the existing link first.")
                link = FamilyLink.objects.create(guardian=request.user, child=child)
        except IntegrityError:
            raise ValidationError("A family invitation or link already exists.") from None
        return Response(self.get_serializer(link).data, status=201)

    @action(detail=True, methods=["post"])
    def accept(self, request, pk=None):
        from .permissions import is_blocked_either_direction

        link = self.get_object()
        if link.child_id != request.user.id:
            raise PermissionDenied("Only the invited account can accept.")
        if is_blocked_either_direction(link.guardian_id, link.child_id):
            raise PermissionDenied()
        link.accepted = True
        link.save(update_fields=["accepted"])
        return Response(self.get_serializer(link).data)

    def perform_update(self, serializer):
        link = serializer.instance
        if link.guardian_id != self.request.user.id or not link.accepted:
            raise PermissionDenied("Only the accepted guardian can change controls.")
        serializer.save()

    def perform_destroy(self, instance):
        # Either person can decline/end a link; never create a coercive lock-in.
        instance.delete()
