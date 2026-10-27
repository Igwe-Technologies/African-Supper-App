from rest_framework import status
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.authentication.permissions import IsAccountActive
from apps.profiles.permissions import is_blocked_either_direction

from .models import Contact
from .serializers import ContactCreateSerializer, ContactSerializer, ContactUpdateSerializer


class ContactListCreateView(APIView):
    """GET /contacts/ - my address book (alphabetical by alias, falling
    back to most-recently-added).
    POST /contacts/ - add a contact by user_id or username.
    """

    permission_classes = [IsAuthenticated, IsAccountActive]

    def get(self, request):
        qs = (
            Contact.objects.filter(owner=request.user)
            .exclude(
                contact_user_id__in=__import__("apps.core.access", fromlist=["blocked_ids"]).blocked_ids(
                    request.user
                )
            )
            .select_related("contact_user", "contact_user__profile")
        )
        serializer = ContactSerializer(qs, many=True, context={"request": request})
        return Response(serializer.data)

    def post(self, request):
        serializer = ContactCreateSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        contact_user = serializer.resolve_user()

        if contact_user.id == request.user.id:
            return Response(
                {"detail": "You cannot add yourself as a contact.", "code": "self_contact"},
                status=status.HTTP_400_BAD_REQUEST,
            )

        if is_blocked_either_direction(request.user.id, contact_user.id):
            return Response(
                {
                    "detail": "You cannot add this user - a block is in place between you.",
                    "code": "blocked",
                },
                status=status.HTTP_400_BAD_REQUEST,
            )

        contact, created = Contact.objects.get_or_create(
            owner=request.user,
            contact_user=contact_user,
            defaults={"alias": serializer.validated_data.get("alias", "")},
        )
        if not created and serializer.validated_data.get("alias"):
            contact.alias = serializer.validated_data["alias"]
            contact.save(update_fields=["alias"])

        out = ContactSerializer(contact, context={"request": request})
        return Response(out.data, status=status.HTTP_201_CREATED if created else status.HTTP_200_OK)


class ContactDetailView(APIView):
    """PATCH /contacts/{id}/ - rename (alias) a contact.
    DELETE /contacts/{id}/ - remove a contact.
    """

    permission_classes = [IsAuthenticated, IsAccountActive]

    def _get_contact(self, request, contact_id):
        try:
            return Contact.objects.select_related("contact_user", "contact_user__profile").get(
                id=contact_id, owner=request.user
            )
        except Contact.DoesNotExist:
            return None

    def patch(self, request, contact_id):
        contact = self._get_contact(request, contact_id)
        if not contact:
            return Response(
                {"detail": "Contact not found.", "code": "not_found"},
                status=status.HTTP_404_NOT_FOUND,
            )
        serializer = ContactUpdateSerializer(contact, data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)
        serializer.save()
        out = ContactSerializer(contact, context={"request": request})
        return Response(out.data)

    def delete(self, request, contact_id):
        contact = self._get_contact(request, contact_id)
        if not contact:
            return Response(
                {"detail": "Contact not found.", "code": "not_found"},
                status=status.HTTP_404_NOT_FOUND,
            )
        contact.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)
