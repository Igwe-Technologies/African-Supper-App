import uuid

from django.urls import reverse
from rest_framework import status
from rest_framework.test import APITestCase


class HealthCheckTests(APITestCase):
    def test_health_check_returns_ok(self):
        url = reverse("health-check")
        response = self.client.get(url)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["status"], "ok")
        self.assertEqual(response.data["database"], "ok")
        self.assertEqual(response.data["cache"], "ok")


class RequestIDMiddlewareTests(APITestCase):
    def test_response_includes_request_id_header(self):
        url = reverse("health-check")
        response = self.client.get(url)
        self.assertIn("X-Request-ID", response)
        # A valid UUID4 string should be present.
        uuid.UUID(response["X-Request-ID"])

    def test_client_supplied_request_id_is_echoed_back(self):
        url = reverse("health-check")
        response = self.client.get(url, HTTP_X_REQUEST_ID="test-request-id-123")
        self.assertEqual(response["X-Request-ID"], "test-request-id-123")


class ErrorEnvelopeTests(APITestCase):
    def test_not_found_error_uses_standard_envelope(self):
        url = reverse("country-detail", args=[uuid.uuid4()])
        response = self.client.get(url)
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)
        self.assertIn("detail", response.data)
        self.assertEqual(response.data["code"], "not_found")

    def test_method_not_allowed_uses_standard_envelope(self):
        url = reverse("country-list")
        response = self.client.post(url, data={})
        self.assertEqual(response.status_code, status.HTTP_405_METHOD_NOT_ALLOWED)
        self.assertEqual(response.data["code"], "method_not_allowed")
