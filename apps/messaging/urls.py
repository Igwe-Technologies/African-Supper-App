from django.urls import path

from . import views
from .downloads import AttachmentDownloadView

app_name = "messaging"

urlpatterns = [
    path("attachments/<uuid:attachment_id>/", AttachmentDownloadView.as_view(), name="attachment-download"),
    path("conversations/", views.ConversationListView.as_view(), name="conversation-list-create"),
    path(
        "conversations/<uuid:conversation_id>/",
        views.ConversationDetailView.as_view(),
        name="conversation-detail",
    ),
    path(
        "conversations/<uuid:conversation_id>/messages/",
        views.MessageListView.as_view(),
        name="message-list-create",
    ),
    path(
        "conversations/<uuid:conversation_id>/messages/attachment/",
        views.MessageAttachmentUploadView.as_view(),
        name="message-attachment-upload",
    ),
    path("conversations/<uuid:conversation_id>/read/", views.MarkReadView.as_view(), name="mark-read"),
    path("messages/<uuid:message_id>/", views.MessageDetailView.as_view(), name="message-detail"),
    path("messages/<uuid:message_id>/reply/", views.MessageReplyView.as_view(), name="message-reply"),
    path("messages/<uuid:message_id>/forward/", views.MessageForwardView.as_view(), name="message-forward"),
    path("messages/<uuid:message_id>/reactions/", views.ReactionView.as_view(), name="message-reactions"),
    path("search/", views.MessageSearchView.as_view(), name="message-search"),
]
