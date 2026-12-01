from django.shortcuts import get_object_or_404
from rest_framework import serializers
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.moderation.cases import decide_case, require_report_permission
from apps.moderation.models import Report


class ModerationQueueView(APIView):
    def get(self, request):
        require_report_permission(request.user)
        reports = Report.objects.filter(status__in=["open", "reviewing"]).order_by("created_at")[:100]
        return Response(
            [
                {
                    "id": str(r.id),
                    "target_type": r.target_type,
                    "target_id": str(r.target_id),
                    "category": r.category,
                    "reason": r.reason,
                    "status": r.status,
                }
                for r in reports
            ]
        )

    def post(self, request):
        require_report_permission(request.user, "change")
        ident = serializers.UUIDField().run_validation(request.data.get("report_id"))
        reason = serializers.CharField(max_length=1000, allow_blank=True).run_validation(
            request.data.get("reason", "")
        )
        report = get_object_or_404(Report, pk=ident)
        result = decide_case(request.user, report, request.data.get("action"), reason)
        return Response({"status": result.status})
