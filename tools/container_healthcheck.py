"""Check the local ASGI listener without exposing credentials or user data."""

import os
import urllib.request

port = int(os.environ.get("PORT", "8000"))
hosts = os.environ.get("DJANGO_ALLOWED_HOSTS", "localhost").split(",")
host = next((h.strip() for h in hosts if h.strip() and "*" not in h), "localhost").lstrip(".")
request = urllib.request.Request(f"http://127.0.0.1:{port}/api/v1/health/", headers={"Host": host})
with urllib.request.urlopen(request, timeout=4) as response:
    if response.status != 200:
        raise SystemExit(1)
