from rest_framework.response import Response
from rest_framework.views import APIView


class PaymentAvailabilityView(APIView):
    def get(self, request):
        return Response(
            {
                "available": False,
                "reason": "Live deposits and withdrawals require a configured, tested payment provider.",
            }
        )

    def post(self, request):
        return Response(
            {
                "detail": "Payment provider not configured. No money has been moved.",
                "code": "provider_unavailable",
            },
            status=503,
        )
