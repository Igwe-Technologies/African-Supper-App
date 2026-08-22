from django.contrib import admin
from django.contrib.auth.admin import UserAdmin as DjangoUserAdmin

from .models import User


@admin.register(User)
class UserAdmin(DjangoUserAdmin):
    ordering = ("-created_at",)
    list_display = ("phone_number", "email", "country", "is_business_account", "is_active", "is_staff")
    list_filter = ("is_active", "is_staff", "is_business_account", "country")
    search_fields = ("phone_number", "email")
    readonly_fields = ("id", "created_at", "updated_at", "last_login_at")

    fieldsets = (
        (None, {"fields": ("phone_number", "email", "password")}),
        ("Profile", {"fields": ("country", "is_business_account")}),
        ("Verification", {"fields": ("phone_verified", "email_verified")}),
        ("Permissions", {"fields": ("is_active", "is_staff", "is_superuser", "groups", "user_permissions")}),
        ("Audit", {"fields": ("id", "created_at", "updated_at", "last_login_at")}),
    )
    add_fieldsets = (
        (None, {"fields": ("phone_number", "password1", "password2")}),
    )
