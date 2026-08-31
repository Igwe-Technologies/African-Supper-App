from django.urls import path

from . import views

app_name = "contacts"

urlpatterns = [
    path("", views.ContactListCreateView.as_view(), name="list-create"),
    path("<uuid:contact_id>/", views.ContactDetailView.as_view(), name="detail"),
]
