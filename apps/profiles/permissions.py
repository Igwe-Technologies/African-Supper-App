"""Centralized privacy-check functions.

Every surface that needs to ask "can user A see/message/call user B?"
should call one of these functions rather than re-implementing the
block + privacy-level logic inline - this is the single source of truth
referenced by apps.profiles' own views today, and will be reused by
apps.messaging/apps.calls in later sprints (see /docs/security.md
"Row-level checks... not just at the view level").

Rule ordering (all four checks share this precedence):
1. A block in EITHER direction always wins - blocked users are fully
   mutually invisible/unreachable regardless of privacy settings.
2. The profile owner always has full access to their own data.
3. Otherwise, defer to the relevant PrivacyLevel field:
   - EVERYONE -> allowed for any authenticated user
   - CONTACTS -> allowed only if the viewer is in the owner's contacts
   - NOBODY   -> never allowed (except the owner, per rule 2)
"""

from __future__ import annotations

from .models import BlockedUser, PrivacyLevel, Profile


def is_blocked_either_direction(user_a_id, user_b_id) -> bool:
    if user_a_id == user_b_id:
        return False
    return BlockedUser.objects.filter(blocker_id=user_a_id, blocked_id=user_b_id).exists() or (
        BlockedUser.objects.filter(blocker_id=user_b_id, blocked_id=user_a_id).exists()
    )


def _is_contact(viewer_id, owner_id) -> bool:
    """A viewer counts as a "contact" of the profile owner if the OWNER
    has added the VIEWER to their address book - i.e. contacts.md's
    Contact(owner_id, contact_user_id) row exists with owner=profile
    owner, contact_user=viewer. This matches the real-world mental model
    ("people I've saved can see more of my stuff"), independent of
    whether the reverse relationship also exists.
    """

    from apps.contacts.models import Contact

    return Contact.objects.filter(owner_id=owner_id, contact_user_id=viewer_id, is_blocked=False).exists()


def _check_privacy_field(viewer_id, profile: Profile, level_field: str) -> bool:
    owner_id = profile.user_id
    if viewer_id == owner_id:
        return True
    if is_blocked_either_direction(viewer_id, owner_id):
        return False

    level = getattr(profile, level_field)
    if level == PrivacyLevel.EVERYONE:
        return True
    if level == PrivacyLevel.NOBODY:
        return False
    # CONTACTS
    return _is_contact(viewer_id, owner_id)


def can_view_profile(viewer_id, profile: Profile) -> bool:
    return _check_privacy_field(viewer_id, profile, "profile_visibility")


def can_view_status(viewer_id, profile: Profile) -> bool:
    return _check_privacy_field(viewer_id, profile, "status_visibility")


def can_message(viewer_id, profile: Profile) -> bool:
    from .family import communication_allowed

    return communication_allowed(viewer_id, profile.user_id) and _check_privacy_field(
        viewer_id, profile, "message_permission"
    )


def can_call(viewer_id, profile: Profile) -> bool:
    from .family import communication_allowed

    return communication_allowed(viewer_id, profile.user_id) and _check_privacy_field(
        viewer_id, profile, "call_permission"
    )
