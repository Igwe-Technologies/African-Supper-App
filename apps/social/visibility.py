from django.db.models import Q
from django.utils import timezone

from apps.contacts.models import Contact
from apps.core.access import blocked_ids, visible_content
from apps.social.models import Follow, Post
from apps.stories.models import Story


def visible_posts(user):
    authors = Follow.objects.filter(follower=user).values("author_id")
    return visible_content(
        Post.objects.filter(is_hidden=False, author__is_active=True),
        user,
        additional=Q(audience="followers", author_id__in=authors),
    )


def visible_stories(user):
    contacts = Contact.objects.filter(contact_user=user, is_blocked=False).values("owner_id")
    return visible_content(
        Story.objects.filter(expires_at__gt=timezone.now(), is_hidden=False, owner__is_active=True),
        user,
        "owner",
        additional=Q(audience="selected", selected_contacts=user, owner_id__in=contacts),
    ).distinct()


def visible_comments(post, user):
    return post.comments.filter(is_hidden=False, author__is_active=True).exclude(
        author_id__in=blocked_ids(user)
    )
