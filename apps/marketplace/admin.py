from django import forms
from django.contrib import admin
from django.core.exceptions import ValidationError

from .appeals import review_appeal
from .models import MarketplaceAppeal


class AppealReviewForm(forms.ModelForm):
    class Meta:
        model = MarketplaceAppeal
        fields = ("status", "review_reason")

    def clean(self):
        data = super().clean()
        if data.get("status") not in ("approved", "rejected") or not data.get("review_reason", "").strip():
            raise ValidationError("Choose approved or rejected and provide a reason.")
        return data


@admin.register(MarketplaceAppeal)
class MarketplaceAppealAdmin(admin.ModelAdmin):
    form = AppealReviewForm
    list_display = ("seller", "status", "created_at", "reviewed_at", "reviewer")
    list_filter = ("status",)
    readonly_fields = ("seller", "reason", "created_at", "reviewed_at", "reviewer")
    fields = readonly_fields + ("status", "review_reason")

    def has_add_permission(self, request):
        return False

    def has_delete_permission(self, request, obj=None):
        return False

    def has_change_permission(self, request, obj=None):
        return super().has_change_permission(request, obj) and (
            obj is None or (obj.status == "pending" and obj.seller_id != request.user.pk)
        )

    def save_model(self, request, obj, form, change):
        review_appeal(obj.pk, request.user, obj.status, obj.review_reason)
