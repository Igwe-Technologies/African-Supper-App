"""Root URL configuration for Sankofa Connect backend.

All API routes are versioned under /api/v1/ so we can evolve the API
(add breaking changes) in future versions without disrupting older
mobile app builds that may still be in the field.
"""

from django.contrib import admin
from django.urls import include, path

api_v1_patterns = [
    path("", include("apps.core.urls")),
    path("", include("apps.country_config.urls")),
    # Future sprints will add:
    # path("auth/", include("apps.authentication.urls")),
    # path("users/", include("apps.users.urls")),
    # path("messaging/", include("apps.messaging.urls")),
    # path("wallet/", include("apps.wallet.urls")),
    # ... etc, one line per module as it is implemented.
]

urlpatterns = [
    path("admin/", admin.site.urls),
    path("api/v1/", include(api_v1_patterns)),
]

# Project-wide JSON error handlers (used when DEBUG=False; Django's
# runserver in DEBUG=True ignores these and shows the debug page instead).
handler404 = "config.error_views.handler404"
handler500 = "config.error_views.handler500"
