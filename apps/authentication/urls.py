from django.urls import path

from . import views
from .identity import LinkedIdentityView
from .recovery import EmailRecoveryConfirmView, EmailRecoveryRequestView

app_name = "authentication"

urlpatterns = [
    path(
        "email/password/reset/request/",
        EmailRecoveryRequestView.as_view(),
        name="email-password-reset-request",
    ),
    path(
        "email/password/reset/confirm/",
        EmailRecoveryConfirmView.as_view(),
        name="email-password-reset-confirm",
    ),
    path("phone/register/", views.PhonePasswordRegistrationView.as_view(), name="phone-password-register"),
    path("identities/", LinkedIdentityView.as_view(), name="linked-identities"),
    path("email/register/", views.EmailRegistrationView.as_view(), name="email-register"),
    # Registration
    path("register/", views.RegisterRequestView.as_view(), name="register-request"),
    path("register/verify/", views.RegisterVerifyView.as_view(), name="register-verify"),
    # OTP login
    path("otp/request/", views.OTPLoginRequestView.as_view(), name="otp-login-request"),
    path("otp/verify/", views.OTPLoginVerifyView.as_view(), name="otp-login-verify"),
    # Password login
    path("login/", views.PasswordLoginView.as_view(), name="password-login"),
    # Email authentication
    path("email/otp/request/", views.EmailOTPLoginRequestView.as_view(), name="email-otp-login-request"),
    path("email/otp/verify/", views.EmailOTPLoginVerifyView.as_view(), name="email-otp-login-verify"),
    path("email/login/", views.EmailPasswordLoginView.as_view(), name="email-password-login"),
    path("email/verify/request/", views.EmailVerifyRequestView.as_view(), name="email-verify-request"),
    path("email/verify/confirm/", views.EmailVerifyConfirmView.as_view(), name="email-verify-confirm"),
    # Token lifecycle
    path("token/refresh/", views.TokenRefreshView.as_view(), name="token-refresh"),
    path("logout/", views.LogoutView.as_view(), name="logout"),
    # Password reset (forgot password)
    path("password/reset/request/", views.PasswordResetRequestView.as_view(), name="password-reset-request"),
    path("password/reset/confirm/", views.PasswordResetConfirmView.as_view(), name="password-reset-confirm"),
    path("password/change/", views.PasswordChangeView.as_view(), name="password-change"),
    # Current user
    path("me/", views.MeView.as_view(), name="me"),
    # Device / session management
    path("devices/", views.DeviceListView.as_view(), name="device-list"),
    path("devices/<uuid:device_id>/", views.DeviceRevokeView.as_view(), name="device-revoke"),
    # Account activation/deactivation
    path("account/deactivate/", views.AccountDeactivateView.as_view(), name="account-deactivate"),
    path(
        "account/reactivate/request/",
        views.AccountReactivateRequestView.as_view(),
        name="account-reactivate-request",
    ),
    path(
        "account/reactivate/confirm/",
        views.AccountReactivateConfirmView.as_view(),
        name="account-reactivate-confirm",
    ),
]
