"""Private S3-compatible media. Downloads must pass application authorization."""

import posixpath
import uuid

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError
from django.conf import settings
from django.core.files import File
from django.core.files.storage import Storage
from django.utils.functional import cached_property
from rest_framework.exceptions import APIException


class MediaStorageUnavailable(APIException):
    status_code = 503
    default_detail = "File storage is temporarily unavailable or full. Please try again later."
    default_code = "storage_unavailable"


class PrivateMediaStorage(Storage):
    @cached_property
    def client(self):
        return boto3.client(
            "s3",
            endpoint_url=settings.MEDIA_S3_ENDPOINT,
            region_name=settings.MEDIA_S3_REGION,
            aws_access_key_id=settings.MEDIA_S3_ACCESS_KEY,
            aws_secret_access_key=settings.MEDIA_S3_SECRET_KEY,
            config=Config(
                signature_version="s3v4",
                s3={"addressing_style": "path"},
                connect_timeout=10,
                read_timeout=30,
                retries={"max_attempts": 2, "mode": "standard"},
                request_checksum_calculation="when_required",
                response_checksum_validation="when_required",
            ),
        )

    def _call(self, operation, **kwargs):
        try:
            return getattr(self.client, operation)(Bucket=settings.MEDIA_S3_BUCKET, **kwargs)
        except ClientError as exc:
            if exc.response["Error"]["Code"] in {"404", "NoSuchKey", "NotFound"}:
                raise FileNotFoundError() from None
            raise MediaStorageUnavailable() from None
        except BotoCoreError:
            raise MediaStorageUnavailable() from None

    def get_available_name(self, name, max_length=None):
        # Original filenames never become storage keys. UUIDs avoid overwrites.
        folder = posixpath.dirname(name)
        suffix = posixpath.splitext(name)[1].lower()[:10]
        return posixpath.join(folder, f"{uuid.uuid4().hex}{suffix}")

    def _save(self, name, content):
        content.seek(0)
        self._call(
            "put_object",
            Key=name,
            Body=content,
            ContentType=getattr(content, "content_type", "application/octet-stream"),
            CacheControl="private, no-store",
        )
        return name

    def _open(self, name, mode="rb"):
        if mode != "rb":
            raise ValueError("Media is read-only after upload.")
        return File(self._call("get_object", Key=name)["Body"], name=name)

    def open_range(self, name, start, end):
        obj = self._call("get_object", Key=name, Range=f"bytes={start}-{end}")
        return File(obj["Body"], name=name)

    def exists(self, name):
        try:
            self._call("head_object", Key=name)
            return True
        except FileNotFoundError:
            return False

    def size(self, name):
        return self._call("head_object", Key=name)["ContentLength"]

    def delete(self, name):
        if name:
            self._call("delete_object", Key=name)

    def url(self, name):
        raise NotImplementedError("Use an authenticated application download endpoint.")
