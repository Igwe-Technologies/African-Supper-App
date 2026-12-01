"""Custom user model.

We define a custom AUTH_USER_MODEL from day one (Sprint 0) because
swapping the user model later in a Django project is extremely painful
(requires rebuilding migration history). The model itself stays minimal
here - phone/email verification, OTP, device/session management are
implemented in apps.authentication in a later sprint.

Design notes:
- Africa-first: phone number is the primary identifier (not email),
  since phone-based signup/OTP is the dominant pattern in target markets.
  Email is optional.
- `country` links to apps.country_config.Country so every user is
  associated with a market from day one (drives currency, limits, KYC).
"""

import uuid

from django.contrib.auth.base_user import AbstractBaseUser, BaseUserManager
from django.contrib.auth.models import PermissionsMixin
from django.db import models

from apps.core.models import TimeStampedModel


class UserManager(BaseUserManager):
    use_in_migrations = True

    def _create_user(self, phone_number, password=None, **extra_fields):
        if not phone_number and not extra_fields.get("email"):
            raise ValueError("Users must have a phone number or email")
        user = self.model(phone_number=phone_number or None, **extra_fields)
        user.set_password(password)
        user.save(using=self._db)
        return user

    def create_user(self, phone_number=None, password=None, **extra_fields):
        extra_fields.setdefault("is_staff", False)
        extra_fields.setdefault("is_superuser", False)
        return self._create_user(phone_number, password, **extra_fields)

    def create_superuser(self, phone_number, password=None, **extra_fields):
        extra_fields.setdefault("is_staff", True)
        extra_fields.setdefault("is_superuser", True)
        extra_fields.setdefault("is_active", True)
        extra_fields.setdefault("phone_verified", True)

        if extra_fields.get("is_staff") is not True:
            raise ValueError("Superuser must have is_staff=True.")
        if extra_fields.get("is_superuser") is not True:
            raise ValueError("Superuser must have is_superuser=True.")

        return self._create_user(phone_number, password, **extra_fields)


class User(AbstractBaseUser, PermissionsMixin, TimeStampedModel):
    """Core account record. Kept intentionally lean - profile/social data
    lives in apps.profiles, not here.
    """

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)

    # E.164 format expected, e.g. +23276000000
    phone_number = models.CharField(max_length=20, unique=True, null=True, blank=True)
    email = models.EmailField(blank=True, null=True, unique=True)

    country = models.ForeignKey(
        "country_config.Country",
        on_delete=models.PROTECT,
        related_name="users",
        null=True,
        blank=True,
        help_text="Market this account is registered in",
    )

    phone_verified = models.BooleanField(default=False)
    email_verified = models.BooleanField(default=False)

    is_active = models.BooleanField(default=True)
    is_staff = models.BooleanField(default=False)

    # Basic account-level flags used across modules (business/creator
    # accounts get dedicated profile records in later sprints; this flag
    # lets other modules quickly branch without a join).
    is_business_account = models.BooleanField(default=False)

    last_login_at = models.DateTimeField(null=True, blank=True)

    objects = UserManager()

    USERNAME_FIELD = "phone_number"
    REQUIRED_FIELDS = []

    class Meta:
        ordering = ["-created_at"]

    def __str__(self):
        return self.phone_number or self.email or str(self.pk)
