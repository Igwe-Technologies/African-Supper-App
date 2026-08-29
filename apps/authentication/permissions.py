from rest_framework.permissions import BasePermission


class IsAccountActive(BasePermission):
    """Extra defense-in-depth check alongside SimpleJWT's own
    `is_active` gate on `JWTAuthentication.get_user()` - belt and
    braces so a deactivated account is rejected even if the token
    backend implementation ever changes.
    """

    message = "This account has been deactivated."

    def has_permission(self, request, view):
        return bool(request.user and request.user.is_authenticated and request.user.is_active)
