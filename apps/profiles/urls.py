from django.urls import path

from apps.notifications.birthdays import BirthdayPreferenceView

from . import views

app_name = "profiles"

urlpatterns = [
    # Own profile
    path("profiles/me/birthday/", BirthdayPreferenceView.as_view(), name="me-birthday"),
    path("profiles/me/", views.MeProfileView.as_view(), name="me"),
    path("profiles/me/username/", views.UsernameView.as_view(), name="me-username"),
    path("profiles/me/avatar/", views.AvatarView.as_view(), name="me-avatar"),
    path("profiles/me/presence/", views.PresenceView.as_view(), name="me-presence"),
    path("profiles/me/privacy/", views.PrivacySettingsView.as_view(), name="me-privacy"),
    # Discovery
    path("profiles/username-available/", views.UsernameAvailabilityView.as_view(), name="username-available"),
    path("profiles/phone-matches/", views.AddressBookMatchesView.as_view(), name="phone-matches"),
    path("profiles/search/", views.SearchView.as_view(), name="search"),
    path(
        "profiles/username/<str:username>/", views.PublicProfileByUsernameView.as_view(), name="by-username"
    ),
    # Blocking
    path("profiles/blocked/", views.BlockedUserListView.as_view(), name="blocked-list"),
    path("profiles/block/", views.BlockUserView.as_view(), name="block"),
    path("profiles/block/<uuid:user_id>/", views.UnblockUserView.as_view(), name="unblock"),
    # Public profile by ID (kept last: most specific paths above must
    # not be shadowed by this catch-all-looking UUID pattern)
    path("profiles/<uuid:user_id>/", views.PublicProfileByIdView.as_view(), name="by-id"),
]
