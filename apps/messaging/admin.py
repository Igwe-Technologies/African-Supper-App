from django.contrib import admin

from .models import Attachment, Conversation, Message, MessageReaction, MessageStatus


@admin.register(Conversation)
class ConversationAdmin(admin.ModelAdmin):
    list_display = ["id", "user_a", "user_b", "last_message_at", "created_at"]
    search_fields = ["user_a__phone_number", "user_b__phone_number"]


@admin.register(Message)
class MessageAdmin(admin.ModelAdmin):
    list_display = ["id", "conversation", "sender", "message_type", "is_deleted", "created_at"]
    list_filter = ["message_type", "is_deleted"]
    search_fields = ["body"]


@admin.register(Attachment)
class AttachmentAdmin(admin.ModelAdmin):
    list_display = ["id", "message", "content_type", "file_size"]


@admin.register(MessageStatus)
class MessageStatusAdmin(admin.ModelAdmin):
    list_display = ["message", "recipient", "delivered_at", "read_at"]


@admin.register(MessageReaction)
class MessageReactionAdmin(admin.ModelAdmin):
    list_display = ["message", "user", "emoji", "created_at"]
