from django.urls import path
from rest_framework.routers import DefaultRouter

from apps.administration.views import ModerationQueueView
from apps.analytics.views import OverviewView
from apps.gifts.views import GiftViewSet
from apps.notifications.shared import SharedReminderViewSet
from apps.payments.views import PaymentAvailabilityView
from apps.profiles.data_rights import DeleteAccountView, DeletionCodeView, ExportDataView
from apps.profiles.family import FamilyViewSet
from apps.wallet.views import WalletViewSet

from .features import (
    BusinessViewSet,
    CallViewSet,
    GroupViewSet,
    ListingViewSet,
    NotificationViewSet,
    OrderViewSet,
    PostViewSet,
    ReminderViewSet,
    ReportViewSet,
    StoryViewSet,
)

router = DefaultRouter()
router.register("family", FamilyViewSet, basename="family")
router.register("shared-reminders", SharedReminderViewSet, basename="shared-reminders")
for prefix, view in [
    ("social/posts", PostViewSet),
    ("stories", StoryViewSet),
    ("businesses", BusinessViewSet),
    ("marketplace/listings", ListingViewSet),
    ("orders", OrderViewSet),
    ("groups", GroupViewSet),
    ("notifications", NotificationViewSet),
    ("reminders", ReminderViewSet),
    ("moderation/reports", ReportViewSet),
    ("calls", CallViewSet),
]:
    router.register(prefix, view, basename=prefix.replace("/", "-"))


router.register("wallets", WalletViewSet, basename="wallets")
router.register("gifts", GiftViewSet, basename="gifts")

urlpatterns = router.urls + [
    path("privacy/export/", ExportDataView.as_view()),
    path("privacy/deletion/code/", DeletionCodeView.as_view()),
    path("privacy/deletion/", DeleteAccountView.as_view()),
    path("payments/availability/", PaymentAvailabilityView.as_view()),
    path("administration/moderation/", ModerationQueueView.as_view()),
    path("analytics/overview/", OverviewView.as_view()),
]
