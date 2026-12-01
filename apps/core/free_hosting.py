"""Prevent apparently successful uploads to ephemeral free hosting."""

from django.core.exceptions import PermissionDenied
from django.core.files.storage import FileSystemStorage
from django.http import JsonResponse


class UploadGuardMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        if request.method in {"POST", "PUT", "PATCH"} and request.content_type in {
            "multipart/form-data",
            "application/octet-stream",
        }:
            return JsonResponse(
                {
                    "detail": "Uploads are disabled in this test deployment until private file storage is connected.",
                    "code": "storage_unavailable",
                },
                status=503,
            )
        return self.get_response(request)


class DisabledUploadStorage(FileSystemStorage):
    def _save(self, name, content):
        raise PermissionDenied("Persistent upload storage has not been connected.")
