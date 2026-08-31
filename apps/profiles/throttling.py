"""Scoped throttle for the user-search endpoint.

Search is the one profiles endpoint that can be abused for enumeration
(scraping usernames/phone-derived data at volume), so it gets its own
tighter, authenticated-user-scoped rate limit on top of the global
`user` throttle rate.
"""

from rest_framework.throttling import UserRateThrottle


class SearchThrottle(UserRateThrottle):
    scope = "profile_search"
