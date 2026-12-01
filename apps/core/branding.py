"""Echo identity shared by Django, Flutter, launcher tooling and media exports."""

import json
from pathlib import Path

from django.utils.translation import gettext

MOBILE = Path(__file__).resolve().parents[2] / "mobile"
BRAND = json.loads((MOBILE / "assets/branding/echo.json").read_text())
NAME = BRAND["name"]
TAGLINE = BRAND["tagline"]
MARK = MOBILE / BRAND["mark"]
WORDS = BRAND["words"]


def brand_context(request):
    return {"brand_name": NAME, "brand_tagline": gettext(BRAND["tagline"])}


def policy_page(request, document):
    from django.shortcuts import render

    policies = json.loads((MOBILE / "assets/branding/policies.json").read_text())
    return render(request, "core/policy.html", {"policy": policies[document]})
