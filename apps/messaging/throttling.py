"""Scoped throttles for apps.messaging endpoints.

Search reuses the same "abuse-resistant search" pattern established in
apps.profiles.throttling.SearchThrottle. Send has its own scope so a
malfunctioning/abusive client can't spam messages at an unbounded rate.
"""

from rest_framework.throttling import UserRateThrottle


class MessageSearchThrottle(UserRateThrottle):
    scope = "message_search"


class MessageSendThrottle(UserRateThrottle):
    scope = "message_send"
