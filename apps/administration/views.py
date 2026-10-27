from django.db import transaction
from django.shortcuts import get_object_or_404
from rest_framework.exceptions import PermissionDenied, ValidationError
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.moderation.models import Report

from .models import AuditEvent


class ModerationQueueView(APIView):
    def get(self, request):
        if not request.user.has_perm("moderation.view_report"):
            raise PermissionDenied()
        reports = Report.objects.filter(status__in=["open", "reviewing"]).order_by("created_at")[:100]
        return Response(
            [
                {
                    "id": str(r.id),
                    "target_type": r.target_type,
                    "target_id": str(r.target_id),
                    "reason": r.reason,
                    "status": r.status,
                }
                for r in reports
            ]
        )

    @transaction.atomic
    def post(self, request):
        if not request.user.has_perm("moderation.change_report"):
            raise PermissionDenied()
        report = get_object_or_404(Report.objects.select_for_update(), pk=request.data.get("report_id"))
        action = request.data.get("action")
        if action == "dismiss":
            report.status = "resolved"
        elif action == "review":
            report.status = "reviewing"
        elif action == "hide" and report.target_type in {"post", "listing"}:
            from apps.marketplace.models import Listing
            from apps.social.models import Post

            model = Post if report.target_type == "post" else Listing
            if not request.user.has_perm(f"{model._meta.app_label}.change_{model._meta.model_name}"):
                raise PermissionDenied()
            model.objects.filter(pk=report.target_id).update(is_hidden=True)
            report.status = "resolved"
        else:
            raise ValidationError("Unsupported action.")
        report.save(update_fields=["status"])
        AuditEvent.objects.create(actor=request.user, action="moderation." + action, target_id=report.id)
        return Response({"status": report.status})
