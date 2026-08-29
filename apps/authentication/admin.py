from django.contrib import admin

from .models import Device, OTPCode


@admin.register(OTPCode)
class OTPCodeAdmin(admin.ModelAdmin):
    # Never expose code_hash in the list/detail view beyond what's needed
    # for support/debugging - the raw code itself is never stored.
    list_display = ("id", "phone_number", "email", "purpose", "channel", "is_used", "attempts", "expires_at")
    list_filter = ("purpose", "channel", "is_used")
    search_fields = ("phone_number", "email")
    readonly_fields = ("id", "code_hash", "created_at", "updated_at")


@admin.register(Device)
class DeviceAdmin(admin.ModelAdmin):
    list_display = ("id", "user", "platform", "device_name", "is_revoked", "last_seen_at")
    list_filter = ("platform", "is_revoked")
    search_fields = ("user__phone_number", "device_id", "device_name")
    readonly_fields = ("id", "refresh_token_jti", "created_at", "updated_at")
