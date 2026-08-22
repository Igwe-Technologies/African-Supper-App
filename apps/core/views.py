from django.db import connection
from django.core.cache import cache
from rest_framework.permissions import AllowAny
from rest_framework.response import Response
from rest_framework.views import APIView


class HealthCheckView(APIView):
    """Liveness/readiness probe used by CI, load balancers and Sprint 0
    acceptance testing. Verifies the app process, DB and cache are reachable.
    """

    permission_classes = [AllowAny]

    def get(self, request):
        db_ok = self._check_database()
        cache_ok = self._check_cache()
        status_ok = db_ok and cache_ok
        return Response(
            {
                "status": "ok" if status_ok else "degraded",
                "database": "ok" if db_ok else "unreachable",
                "cache": "ok" if cache_ok else "unreachable",
                "service": "sankofa-connect-backend",
            },
            status=200 if status_ok else 503,
        )

    def _check_database(self):
        try:
            with connection.cursor() as cursor:
                cursor.execute("SELECT 1")
            return True
        except Exception:
            return False

    def _check_cache(self):
        try:
            cache.set("healthcheck", "ok", timeout=5)
            return cache.get("healthcheck") == "ok"
        except Exception:
            return False
