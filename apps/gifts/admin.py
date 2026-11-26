from django.contrib import admin

from .models import Gift, GiftReceipt


class ReadOnlyAdmin(admin.ModelAdmin):
    def has_add_permission(self, request):
        return False

    def has_change_permission(self, request, obj=None):
        return False

    def has_delete_permission(self, request, obj=None):
        return False


admin.site.register(GiftReceipt, ReadOnlyAdmin)


@admin.register(Gift)
class GiftAdmin(admin.ModelAdmin):
    list_display = ("name", "coin_cost", "price", "currency", "is_active")

    def save_model(self, request, obj, form, change):
        super().save_model(request, obj, form, change)
        from apps.administration.models import AuditEvent

        AuditEvent.objects.create(actor=request.user, action="gift.catalogue.change", target_id=obj.id)
