from django.urls import path

from . import views
from .discovery import DiscoverContactsView

app_name = "contacts"

urlpatterns = [
    path("discover/", DiscoverContactsView.as_view(), name="discover"),
    path("", views.ContactListCreateView.as_view(), name="list-create"),
    path("<uuid:contact_id>/", views.ContactDetailView.as_view(), name="detail"),
]
