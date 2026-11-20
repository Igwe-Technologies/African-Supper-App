"""Only the item selected by a reporter becomes evidence for that case."""

from django.db import transaction
from django.db.models import Q
from django.shortcuts import get_object_or_404
from rest_framework.exceptions import PermissionDenied, ValidationError

from apps.administration.models import AuditEvent
from apps.core.access import blocked_ids
from apps.marketplace.models import Listing
from apps.messaging.history import visible_messages
from apps.messaging.models import Message
from apps.notifications.models import Notification
from apps.social.models import Comment, Post
from apps.social.visibility import visible_posts, visible_stories
from apps.stories.models import Story

HIDE_MODELS = {"post": Post, "story": Story, "comment": Comment, "listing": Listing}


def capture_evidence(user, kind, ident):
    if kind == "post":
        item = get_object_or_404(visible_posts(user), pk=ident)
    elif kind == "story":
        item = get_object_or_404(visible_stories(user), pk=ident)
    elif kind == "comment":
        comments = Comment.objects.filter(
            post__in=visible_posts(user), is_hidden=False, author__is_active=True
        )
        item = get_object_or_404(comments.exclude(author_id__in=blocked_ids(user)), pk=ident)
    elif kind == "message":
        messages = visible_messages(
            Message.objects.filter(
                Q(conversation__user_a=user) | Q(conversation__user_b=user), is_deleted=False
            ),
            user.id,
        )
        item = get_object_or_404(messages.exclude(sender=user), pk=ident)
    elif kind == "listing":
        item = get_object_or_404(Listing, pk=ident, is_published=True, is_hidden=False)
    else:
        item = get_object_or_404(type(user).objects.select_related("profile"), pk=ident, is_active=True)
        return {"text": f"@{item.profile.username}"}
    evidence = {"text": getattr(item, "body", getattr(item, "title", ""))}
    if kind in {"post", "story"}:
        evidence["media"] = [
            {"id": str(m.id), "kind": m.kind, "has_cover": bool(m.cover)} for m in item.media.all()
        ]
    if kind == "message":
        evidence["message_type"] = item.message_type
    return evidence


def can_take_down(user, model):
    return user.has_perm("moderation.take_down_reported_content") or user.has_perm(
        f"{model._meta.app_label}.change_{model._meta.model_name}"
    )


def can_warn(user):
    return user.has_perm("moderation.warn_reported_account") or user.has_perm("users.change_user")


def require_report_permission(user, mode="view"):
    if not user.is_active or not user.is_staff or not user.has_perm(f"moderation.{mode}_report"):
        raise PermissionDenied()


@transaction.atomic
def decide_case(user, report, action, reason):
    require_report_permission(user, "change")
    from apps.moderation.models import Report

    report = Report.objects.select_for_update().get(pk=report.pk)
    if report.status == "resolved":
        raise ValidationError("This case is already resolved.")
    if report.reporter_id == user.pk:
        raise PermissionDenied("Another moderator must review your report.")
    if action not in {"review", "dismiss", "hide", "warn"}:
        raise ValidationError("Choose a supported moderation action.")
    if action != "review" and not reason:
        raise ValidationError("Record a reason before resolving the case.")
    if action == "hide":
        model = HIDE_MODELS.get(report.target_type)
        if not model:
            raise ValidationError("This item does not support takedown.")
        if not can_take_down(user, model):
            raise PermissionDenied()
        if not model.objects.filter(pk=report.target_id).update(is_hidden=True):
            raise ValidationError("This item is no longer available.")
    if action == "warn":
        if report.target_type != "user" or not can_warn(user):
            raise PermissionDenied()
        target = get_object_or_404(type(user), pk=report.target_id, is_active=True)
        if target.is_staff and not user.is_superuser:
            raise PermissionDenied("Staff account reports need owner review.")
        Notification.objects.create(
            user=target,
            kind="moderation_warning",
            text="The moderation team has issued a warning. Please review the community rules before posting.",
        )
    report.status = "reviewing" if action == "review" else "resolved"
    report.decision = action
    report.decision_reason = reason
    report.save(update_fields=["status", "decision", "decision_reason", "updated_at"])
    AuditEvent.objects.create(actor=user, action=f"moderation.{action}", target_id=report.id)
    return report
