"""Private, session-authenticated dashboard for owners and moderators."""

from functools import wraps

from django.contrib.admin.views.decorators import staff_member_required
from django.core.exceptions import PermissionDenied
from django.core.paginator import Paginator
from django.shortcuts import get_object_or_404, redirect, render
from django.views.decorators.cache import never_cache
from django.views.decorators.http import require_GET, require_http_methods
from rest_framework.exceptions import PermissionDenied as ApiPermissionDenied
from rest_framework.exceptions import ValidationError

from apps.administration.models import AuditEvent
from apps.analytics.views import overview
from apps.moderation.cases import HIDE_MODELS, can_take_down, can_warn, decide_case
from apps.moderation.models import Report
from apps.social.engagement import post_metrics
from apps.social.media import media_response
from apps.social.models import ContentMedia, Post


def staff_dashboard(view):
    @staff_member_required(login_url="staff_sign_in")
    @never_cache
    @wraps(view)
    def wrapped(request, *args, **kwargs):
        response = view(request, *args, **kwargs)
        response["X-Robots-Tag"] = "noindex, nofollow"
        response["Referrer-Policy"] = "no-referrer"
        return response

    return wrapped


def can_review(user):
    return user.has_perm("moderation.view_report")


@staff_dashboard
@require_GET
def dashboard_home(request):
    if not request.user.has_perm("administration.view_community_analytics"):
        if can_review(request.user):
            return redirect("staff_reports")
        raise PermissionDenied()
    days = 30 if request.GET.get("days") == "30" else 7
    return render(request, "administration/overview.html", {"metrics": overview(days), "days": days})


@staff_dashboard
@require_GET
def content_analytics(request):
    if not request.user.has_perm("administration.view_community_analytics"):
        raise PermissionDenied()
    posts = Post.objects.filter(audience="public", is_hidden=False).select_related("author__profile")
    page = Paginator(posts.order_by("-created_at", "-id"), 20).get_page(request.GET.get("page"))
    rows = [{"post": post, "metrics": post_metrics(post)} for post in page]
    return render(request, "administration/content.html", {"page": page, "rows": rows})


@staff_dashboard
@require_GET
def reports(request):
    if not can_review(request.user):
        raise PermissionDenied()
    status = request.GET.get("status", "open")
    qs = Report.objects.order_by("-created_at", "-id")
    if status == "resolved":
        qs = qs.filter(status="resolved")
    else:
        qs = qs.exclude(status="resolved")
    page = Paginator(qs, 30).get_page(request.GET.get("page"))
    return render(request, "administration/reports.html", {"page": page, "status": status})


@staff_dashboard
@require_http_methods(["GET", "POST"])
def case(request, report_id):
    if not can_review(request.user):
        raise PermissionDenied()
    report = get_object_or_404(Report, pk=report_id)
    error = ""
    if request.method == "POST":
        reason = request.POST.get("reason", "").strip()
        if len(reason) > 1000:
            error = "Use 1,000 characters or fewer."
        else:
            try:
                decide_case(request.user, report, request.POST.get("action"), reason)
            except ApiPermissionDenied as exc:
                raise PermissionDenied() from exc
            except ValidationError as exc:
                error = " ".join(str(message) for message in exc.detail)
            else:
                return redirect("staff_case", report_id=report.pk)
    AuditEvent.objects.create(actor=request.user, action="moderation.view_case", target_id=report.pk)
    model = HIDE_MODELS.get(report.target_type)
    actions = [("review", "Mark in review"), ("dismiss", "Resolve without action")]
    if model and can_take_down(request.user, model):
        actions.append(("hide", "Take down content"))
    if report.target_type == "user" and can_warn(request.user):
        actions.append(("warn", "Warn account"))
    can_act = request.user.has_perm("moderation.change_report") and request.user.id != report.reporter_id
    return render(
        request,
        "administration/case.html",
        {
            "report": report,
            "actions": actions,
            "can_act": can_act,
            "error": error,
            "history": AuditEvent.objects.filter(target_id=report.id, action__startswith="moderation.")
            .exclude(action="moderation.view_case")
            .select_related("actor__profile")
            .order_by("-created_at")[:30],
        },
        status=400 if error else 200,
    )


@staff_dashboard
@require_GET
def case_media(request, report_id, media_id, cover=False):
    if not can_review(request.user):
        raise PermissionDenied()
    report = get_object_or_404(Report, pk=report_id, target_type__in=["post", "story"])
    eligible = [m["id"] for m in report.evidence.get("media", [])]
    media = get_object_or_404(
        ContentMedia, pk=media_id, id__in=eligible, **{f"{report.target_type}_id": report.target_id}
    )
    AuditEvent.objects.create(actor=request.user, action="moderation.view_media", target_id=report.pk)
    return media_response(media, cover)
