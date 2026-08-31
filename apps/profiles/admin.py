from django.contrib import admin

from .models import BlockedUser, Profile


@admin.register(Profile)
class ProfileAdmin(admin.ModelAdmin):
    list_display = ["username", "display_name", "user", "is_online", "created_at"]
    search_fields = ["username", "display_name", "user__phone_number"]
    list_filter = ["profile_visibility", "status_visibility", "is_online"]


@admin.register(BlockedUser)
class BlockedUserAdmin(admin.ModelAdmin):
    list_display = ["blocker", "blocked", "created_at"]
    search_fields = ["blocker__phone_number", "blocked__phone_number"]
