from django.db import transaction
from django.utils import timezone
from rest_framework import serializers, viewsets
from rest_framework.decorators import action
from rest_framework.exceptions import PermissionDenied, ValidationError
from rest_framework.response import Response

from apps.core.access import blocked_ids
from apps.groups.models import Membership
from apps.messaging.models import Conversation

from .models import Reminder, ReminderInvitation, SharedReminder
from .targets import resolve_target


class SharedSerializer(serializers.ModelSerializer):
    my_status = serializers.SerializerMethodField()

    def get_my_status(self, obj):
        return obj.invitations.get(user=self.context["request"].user).status

    class Meta:
        model = SharedReminder
        fields = ["id", "owner", "title", "due_at", "target_type", "target_id", "cancelled", "my_status"]
        read_only_fields = ["id", "owner", "cancelled", "my_status"]

    def validate_due_at(self, value):
        if value <= timezone.now():
            raise ValidationError("Choose a future time.")
        return value

    def validate(self, data):
        if not resolve_target(self.context["request"].user, data["target_type"], data["target_id"]):
            raise ValidationError("Conversation unavailable.")
        return data


class SharedReminderViewSet(viewsets.ModelViewSet):
    serializer_class = SharedSerializer
    http_method_names = ["get", "post", "delete", "head", "options"]

    def get_queryset(self):
        return (
            SharedReminder.objects.filter(invitations__user=self.request.user)
            .exclude(owner_id__in=blocked_ids(self.request.user))
            .order_by("-created_at")
        )

    @transaction.atomic
    def perform_create(self, serializer):
        s = serializer.save(owner=self.request.user)
        if s.target_type == "chat":
            c = Conversation.objects.get(pk=s.target_id)
            ids = [c.user_a_id, c.user_b_id]
        else:
            ids = list(
                Membership.objects.filter(group_id=s.target_id, accepted=True)
                .exclude(user_id__in=blocked_ids(self.request.user))
                .values_list("user_id", flat=True)[:201]
            )
        if len(ids) > 200:
            raise ValidationError("Shared reminders currently support up to 200 participants.")
        for ident in ids:
            i = ReminderInvitation.objects.create(shared=s, user_id=ident)
            if ident == self.request.user.id:
                self.accept_invitation(i)

    @staticmethod
    def accept_invitation(i):
        s = i.shared
        i.reminder = Reminder.objects.create(
            user=i.user, title=s.title, due_at=s.due_at, target_type=s.target_type, target_id=s.target_id
        )
        i.status = "accepted"
        i.save(update_fields=["reminder", "status"])

    @action(detail=True, methods=["post"])
    @transaction.atomic
    def respond(self, request, pk=None):
        shared = self.get_object()
        shared = SharedReminder.objects.select_for_update().get(pk=shared.pk)
        if (
            shared.cancelled
            or shared.due_at <= timezone.now()
            or not resolve_target(request.user, shared.target_type, shared.target_id)
        ):
            raise ValidationError("This invitation is no longer available.")
        i = ReminderInvitation.objects.select_for_update().get(shared=shared, user=request.user)
        if i.status != "pending":
            return Response(self.get_serializer(shared).data)
        choice = request.data.get("accept")
        if type(choice) is not bool:
            raise ValidationError("Choose accept or decline.")
        if choice:
            self.accept_invitation(i)
        else:
            i.status = "declined"
            i.save(update_fields=["status"])
        return Response(self.get_serializer(shared).data)

    @transaction.atomic
    def perform_destroy(self, instance):
        if instance.owner_id != self.request.user.id:
            raise PermissionDenied("Only the organizer can cancel for everyone.")
        instance = SharedReminder.objects.select_for_update().get(pk=instance.pk)
        instance.cancelled = True
        instance.save(update_fields=["cancelled"])
        Reminder.objects.filter(pk__in=instance.invitations.values("reminder_id")).delete()
