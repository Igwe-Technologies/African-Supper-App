from django.test import TestCase

from .models import User


class UserModelTests(TestCase):
    def test_create_user_with_phone_number(self):
        user = User.objects.create_user(phone_number="+23276000001", password="StrongPass123")
        self.assertTrue(user.check_password("StrongPass123"))
        self.assertFalse(user.is_staff)
        self.assertFalse(user.is_superuser)
        self.assertTrue(user.is_active)

    def test_create_superuser(self):
        admin = User.objects.create_superuser(phone_number="+23276000002", password="StrongPass123")
        self.assertTrue(admin.is_staff)
        self.assertTrue(admin.is_superuser)

    def test_phone_number_is_unique(self):
        User.objects.create_user(phone_number="+23276000003", password="StrongPass123")
        with self.assertRaises(Exception):
            User.objects.create_user(phone_number="+23276000003", password="AnotherPass123")
