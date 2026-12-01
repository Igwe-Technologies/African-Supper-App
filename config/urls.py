"""Root URL configuration for Sankofa Connect backend.

All API routes are versioned under /api/v1/ so we can evolve the API
(add breaking changes) in future versions without disrupting older
mobile app builds that may still be in the field.
"""

from django.contrib import admin
from django.urls import include, path

from apps.administration import dashboard
from apps.administration.signin import staff_sign_in
from apps.core.branding import policy_page
from apps.groups.invites import invite_landing
from apps.social.views import shared_post

api_v1_patterns = [
    path("", include("apps.core.product_urls")),
    path("", include("apps.core.urls")),
    path("", include("apps.country_config.urls")),
    path("auth/", include("apps.authentication.urls")),
    path("", include("apps.profiles.urls")),
    path("contacts/", include("apps.contacts.urls")),
    path("messaging/", include("apps.messaging.urls")),
    # Future sprints will add:
    # path("wallet/", include("apps.wallet.urls")),
    # ... etc, one line per module as it is implemented.
]

urlpatterns = [
    path("admin/", admin.site.urls),
    path("staff/sign-in/", staff_sign_in, name="staff_sign_in"),
    path("staff/", dashboard.dashboard_home, name="staff_home"),
    path("staff/content/", dashboard.content_analytics, name="staff_content"),
    path("staff/reports/", dashboard.reports, name="staff_reports"),
    path("staff/reports/<uuid:report_id>/", dashboard.case, name="staff_case"),
    path(
        "staff/reports/<uuid:report_id>/media/<uuid:media_id>/", dashboard.case_media, name="staff_case_media"
    ),
    path(
        "staff/reports/<uuid:report_id>/media/<uuid:media_id>/cover/",
        dashboard.case_media,
        {"cover": True},
        name="staff_case_cover",
    ),
    path("privacy/", policy_page, {"document": "privacy"}, name="echo_privacy"),
    path("terms/", policy_page, {"document": "terms"}, name="echo_terms"),
    path("community/posts/<uuid:post_id>/", shared_post, name="shared_post"),
    path("community/echoes/<uuid:post_id>/", shared_post, name="shared_echo"),
    path("groups/join/", invite_landing, name="group_invite_landing"),
    path(
        "api/v1/profiles/<uuid:user_id>/avatar/",
        __import__("apps.profiles.downloads", fromlist=["AvatarDownloadView"]).AvatarDownloadView.as_view(),
    ),
    path("api/v1/", include(api_v1_patterns)),
]

# Project-wide JSON error handlers (used when DEBUG=False; Django's
# runserver in DEBUG=True ignores these and shows the debug page instead).
handler404 = "config.error_views.handler404"
handler500 = "config.error_views.handler500"
