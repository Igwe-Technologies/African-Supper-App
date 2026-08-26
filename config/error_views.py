"""Project-wide JSON error handlers for paths outside DRF's routing
(e.g. a completely unmatched URL). Keeps the error envelope consistent
with apps.core.exceptions.custom_exception_handler even when DRF's
exception handler never gets a chance to run.
"""

from django.http import JsonResponse


def handler404(request, exception=None):
    return JsonResponse(
        {"detail": "The requested resource was not found.", "code": "not_found"},
        status=404,
    )


def handler500(request):
    return JsonResponse(
        {"detail": "An unexpected error occurred.", "code": "internal_error"},
        status=500,
    )
