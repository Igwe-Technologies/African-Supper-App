"""Root URL configuration for Sankofa Connect backend.

All API routes are versioned under /api/v1/ so we can evolve the API
(add breaking changes) in future versions without disrupting older
mobile app builds that may still be in the field.
"""

from django.conf import settings
from django.conf.urls.static import static
from django.contrib import admin
from django.urls import include, path

api_v1_patterns = [
    path("", include("apps.core.urls")),
    path("", include("apps.country_config.urls")),
    path("auth/", include("apps.authentication.urls")),
    path("", include("apps.profiles.urls")),
    path("contacts/", include("apps.contacts.urls")),
    # Future sprints will add:
    # path("messaging/", include("apps.messaging.urls")),
    # path("wallet/", include("apps.wallet.urls")),
    # ... etc, one line per module as it is implemented.
]

urlpatterns = [
    path("admin/", admin.site.urls),
    path("api/v1/", include(api_v1_patterns)),
]

# Serve user-uploaded media (avatars) locally in dev/sandbox only - a
# real deployment serves MEDIA_URL from the S3-compatible object store
# directly (see architecture.md), never from the Django process.
if settings.DEBUG:
    urlpatterns += static(settings.MEDIA_URL, document_root=settings.MEDIA_ROOT)

# Project-wide JSON error handlers (used when DEBUG=False; Django's
# runserver in DEBUG=True ignores these and shows the debug page instead).
handler404 = "config.error_views.handler404"
handler500 = "config.error_views.handler500"
