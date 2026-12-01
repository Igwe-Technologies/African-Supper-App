import logging

from django.db import transaction
from django.db.models.signals import post_delete
from django.dispatch import receiver
from django.http import FileResponse
from rest_framework.exceptions import NotFound

from .models import Group, GroupMessage

logger = logging.getLogger(__name__)


def delete_file(field):
    if not field:
        return
    try:
        field.storage.delete(field.name)
    except Exception:
        logger.warning("Could not delete a group media object.")


@receiver(post_delete, sender=Group)
@receiver(post_delete, sender=GroupMessage)
def purge_group_file(sender, instance, **kwargs):
    field = instance.avatar if sender is Group else instance.voice_file
    transaction.on_commit(lambda: delete_file(field))


def private_group_file(field, content_type, filename):
    if not field:
        raise NotFound()
    try:
        response = FileResponse(field.open("rb"), content_type=content_type, filename=filename)
    except FileNotFoundError:
        raise NotFound() from None
    response["Cache-Control"] = "private, no-store"
    response["X-Content-Type-Options"] = "nosniff"
    return response
