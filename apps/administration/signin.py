"""Staff sessions use the existing account password and accept email or phone."""

from django import forms
from django.contrib.auth import get_user_model, login
from django.contrib.auth.hashers import make_password
from django.core.cache import cache
from django.shortcuts import redirect, render
from django.urls import reverse
from django.utils.crypto import salted_hmac
from django.utils.http import url_has_allowed_host_and_scheme
from django.views.decorators.cache import never_cache
from django.views.decorators.csrf import csrf_protect
from django.views.decorators.http import require_http_methods


class StaffSignInForm(forms.Form):
    identity = forms.CharField(
        label="Email address or phone number",
        max_length=254,
        widget=forms.TextInput(attrs={"autocomplete": "username"}),
    )
    password = forms.CharField(
        max_length=128,
        strip=False,
        widget=forms.PasswordInput(attrs={"autocomplete": "current-password"}),
    )


def allow_attempt(scope, value, limit):
    digest = salted_hmac("sankofa.staff.login", f"{scope}:{value}").hexdigest()
    key = "staff-login:" + digest
    if cache.add(key, 1, 900):
        return True
    try:
        return cache.incr(key) <= limit
    except ValueError:
        # The key may have expired between add and increment.
        return cache.add(key, 1, 900)


@never_cache
@csrf_protect
@require_http_methods(["GET", "POST"])
def staff_sign_in(request):
    if request.user.is_authenticated and request.user.is_staff:
        return redirect("staff_home")
    destination = request.POST.get("next") or request.GET.get("next") or ""
    if not url_has_allowed_host_and_scheme(
        destination, allowed_hosts={request.get_host()}, require_https=request.is_secure()
    ) or not destination.startswith("/staff/"):
        destination = reverse("staff_home")
    form = StaffSignInForm(request.POST if request.method == "POST" else None)
    status = 200
    if request.method == "POST" and form.is_valid():
        identity = form.cleaned_data["identity"].strip().lower()
        password = form.cleaned_data["password"]
        if not allow_attempt("source", request.META.get("REMOTE_ADDR", ""), 40) or not allow_attempt(
            "identity", identity, 5
        ):
            form.add_error(None, "Too many attempts. Try again in 15 minutes.")
            status = 429
        else:
            users = get_user_model().objects
            field = "email__iexact" if "@" in identity else "phone_number"
            matched = list(users.filter(**{field: identity})[:2])
            user = matched[0] if len(matched) == 1 else None
            if user is None:
                make_password(password)
            if user is not None and user.check_password(password) and user.is_staff and user.is_active:
                login(request, user, backend="django.contrib.auth.backends.ModelBackend")
                return redirect(destination)
            form.add_error(None, "These credentials could not sign in to the staff dashboard.")
            status = 400
    response = render(
        request, "administration/signin.html", {"form": form, "next": destination}, status=status
    )
    response["X-Robots-Tag"] = "noindex, nofollow"
    response["Referrer-Policy"] = "same-origin"
    return response
