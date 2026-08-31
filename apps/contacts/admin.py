from django.contrib import admin

from .models import Contact


@admin.register(Contact)
class ContactAdmin(admin.ModelAdmin):
    list_display = ["owner", "contact_user", "alias", "created_at"]
    search_fields = ["owner__phone_number", "contact_user__phone_number", "alias"]
