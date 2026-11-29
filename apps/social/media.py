"""Staged community uploads and access-controlled playback."""

import json
import logging
import math
import os
import subprocess
import tempfile
from datetime import timedelta
from hashlib import sha256
from pathlib import Path
from threading import BoundedSemaphore

from django.core.files import File
from django.db import IntegrityError, transaction
from django.db.models import Q
from django.db.models.signals import post_delete
from django.dispatch import receiver
from django.http import FileResponse, Http404, HttpResponse
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework import serializers
from rest_framework.exceptions import APIException, ValidationError
from rest_framework.parsers import MultiPartParser
from rest_framework.response import Response
from rest_framework.throttling import UserRateThrottle
from rest_framework.views import APIView

from apps.core.media_validation import clean_photo
from apps.social.models import ContentMedia
from apps.social.video_effects import VIDEO_FILTERS, VIDEO_STICKERS, artwork
from apps.social.visibility import visible_posts, visible_stories

logger = logging.getLogger(__name__)
video_slots = BoundedSemaphore(1)
MAX_BYTES = 24 * 1024 * 1024
STAGING_AGE = timedelta(days=1)


class MediaBusy(APIException):
    status_code = 503
    default_detail = "Video processing is busy. Keep your draft and try again shortly."


def staged(user):
    return ContentMedia.objects.filter(owner=user, post__isnull=True, story__isnull=True)


def clean_video(
    upload, media, start, end, cover_time, *, look="original", sticker="none", caption="", custom_cover=None
):
    from imageio_ffmpeg import get_ffmpeg_exe

    if not video_slots.acquire(blocking=False):
        raise MediaBusy()
    try:
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "input.mp4"
            target = Path(directory) / "video.mp4"
            cover = Path(directory) / "cover.jpg"
            with source.open("wb") as stream:
                for chunk in upload.chunks():
                    stream.write(chunk)
            # Accept MP4/MOV only. No network/protocol expansion, metadata or
            # external data references. Limit output, resolution and worker time.
            command = [get_ffmpeg_exe(), "-nostdin", "-loglevel", "error", "-y"]
            scaling = "scale=720:720:force_original_aspect_ratio=decrease:force_divisible_by=2,fps=24"
            look_filter = VIDEO_FILTERS[look]
            chain = ",".join(filter(None, [scaling, look_filter]))
            overlay_input, overlays = [], ["-vf", chain]
            video_map = "0:v:0"
            if caption or sticker != "none":
                png = Path(directory) / "overlay.png"
                artwork(caption, sticker, png)
                overlay_input = ["-i", os.fspath(png)]
                overlays = [
                    "-filter_complex_threads",
                    "1",
                    "-filter_complex",
                    f"[0:v]{chain}[video];[1:v][video]scale2ref=w=main_w*0.88:h=ow*192/600[art][base];"
                    "[base][art]overlay=(W-w)/2:H-h-H*0.04[v]",
                ]
                video_map = "[v]"
            subprocess.run(
                command
                + [
                    "-protocol_whitelist",
                    "file,pipe",
                    "-threads",
                    "1",
                    "-ss",
                    str(start),
                    "-f",
                    "mov",
                    "-i",
                    os.fspath(source),
                    *overlay_input,
                    "-t",
                    str(end - start),
                    "-map",
                    video_map,
                    "-map",
                    "0:a:0?",
                    "-map_metadata",
                    "-1",
                    "-map_chapters",
                    "-1",
                    "-filter_threads",
                    "1",
                    *overlays,
                    "-c:v",
                    "libx264",
                    "-threads",
                    "1",
                    "-preset",
                    "ultrafast",
                    "-crf",
                    "26",
                    "-maxrate",
                    "1500k",
                    "-bufsize",
                    "3000k",
                    "-pix_fmt",
                    "yuv420p",
                    "-c:a",
                    "aac",
                    "-b:a",
                    "96k",
                    "-movflags",
                    "+faststart",
                    "-fs",
                    str(MAX_BYTES),
                    os.fspath(target),
                ],
                check=True,
                timeout=80,
                capture_output=True,
            )
            if not 0 < target.stat().st_size < MAX_BYTES:
                raise ValueError("Clip is too large.")
            # Read the sanitized output's actual duration rather than treating
            # client-selected trim boundaries as playback or analytics duration.
            from imageio_ffmpeg import read_frames

            metadata_reader = read_frames(os.fspath(target))
            try:
                duration = float(next(metadata_reader)["duration"])
            finally:
                metadata_reader.close()
            if not 0 < duration <= end - start + 0.2:
                raise ValueError("Invalid clip duration.")
            media.duration_seconds = max(1, round(duration))
            if custom_cover is None:
                subprocess.run(
                    command
                    + [
                        "-ss",
                        str(max(0, min(cover_time, duration - 0.1))),
                        "-i",
                        os.fspath(target),
                        "-vf",
                        "scale=480:480:force_original_aspect_ratio=decrease:force_divisible_by=2",
                        "-frames:v",
                        "1",
                        "-map_metadata",
                        "-1",
                        os.fspath(cover),
                    ],
                    check=True,
                    timeout=15,
                    capture_output=True,
                )
            with target.open("rb") as stream:
                content = File(stream)
                content.content_type = "video/mp4"
                media.file.save("video.mp4", content, save=False)
            if custom_cover is None:
                with cover.open("rb") as stream:
                    content = File(stream)
                    content.content_type = "image/jpeg"
                    media.cover.save("cover.jpg", content, save=False)
            else:
                media.cover.save("cover.jpg", custom_cover, save=False)
    except (subprocess.SubprocessError, OSError, RuntimeError, ValueError, KeyError, StopIteration):
        raise ValidationError(
            {"file": "Choose a valid MP4 or MOV clip and check the trim and cover times."}
        ) from None
    finally:
        video_slots.release()


def media_data(media, downloads_allowed=False):
    path = f"social/media/{media.id}/"
    return {
        "id": str(media.id),
        "kind": media.kind,
        "duration_seconds": media.duration_seconds,
        "path": path,
        "cover_path": f"{path}cover/" if media.cover else None,
        "download_path": f"{path}download/" if downloads_allowed else None,
    }


def discard_media_files(media):
    for field in (media.file, media.cover):
        if field and field._committed:
            try:
                field.storage.delete(field.name)
            except Exception:
                logger.warning("Community object deletion failed for media record %s", media.id)


@receiver(post_delete, sender=ContentMedia)
def purge_deleted_media(sender, instance, **kwargs):
    transaction.on_commit(lambda: discard_media_files(instance))


class UploadThrottle(UserRateThrottle):
    scope = "community_upload"
    rate = "15/min"


class UploadSerializer(serializers.Serializer):
    file = serializers.FileField()
    kind = serializers.ChoiceField(choices=["photo", "video"])
    upload_key = serializers.UUIDField(required=False)
    start = serializers.FloatField(default=0, min_value=0, max_value=600)
    end = serializers.FloatField(required=False, min_value=0.1, max_value=690)
    cover_time = serializers.FloatField(default=0, min_value=0, max_value=90)
    video_filter = serializers.ChoiceField(choices=VIDEO_FILTERS, default="original")
    sticker = serializers.ChoiceField(choices=VIDEO_STICKERS, default="none")
    video_caption = serializers.CharField(default="", allow_blank=True, max_length=140)
    cover = serializers.FileField(required=False)

    def validate(self, data):
        if data["file"].size > MAX_BYTES:
            raise ValidationError({"file": "Choose a file smaller than 24 MB."})
        if "cover" in data:
            if data["kind"] != "video" or data["cover"].size > 4 * 1024 * 1024:
                raise ValidationError({"cover": "Choose a cover photo under 4 MB for your video."})
            try:
                data["cover"] = clean_photo(data["cover"], max_dimension=720)
            except (ValueError, OSError, SyntaxError):
                raise ValidationError({"cover": "Choose a valid cover photo."}) from None
        data["video_caption"] = " ".join(data["video_caption"].split())
        if data["kind"] == "video":
            if not all(math.isfinite(data[k]) for k in ("start", "end", "cover_time") if k in data):
                raise ValidationError("Select valid trim and cover times.")
            if "end" in data and not 0 < data["end"] - data["start"] <= 90:
                raise ValidationError({"end": "Trim the video to at most 90 seconds."})
            if "end" in data and data["cover_time"] >= data["end"] - data["start"]:
                raise ValidationError({"cover_time": "Pick a cover within the selected clip."})
        return data


def upload_fingerprint(data):
    digest = sha256()
    properties = {name: value for name, value in data.items() if name not in {"file", "cover", "upload_key"}}
    digest.update(json.dumps(properties, sort_keys=True).encode())
    for field in ("file", "cover"):
        if data.get(field):
            digest.update(str(data[field].size).encode() + b":")
            for chunk in data[field].chunks():
                digest.update(chunk)
            data[field].seek(0)
    return digest.hexdigest()


class ContentMediaUploadView(APIView):
    parser_classes = [MultiPartParser]
    throttle_classes = [UploadThrottle]

    def post(self, request):
        serializer = UploadSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        drafts = staged(request.user)
        drafts.filter(created_at__lt=timezone.now() - STAGING_AGE).delete()
        key = data.get("upload_key")
        fingerprint = upload_fingerprint(data) if key else ""
        previous = ContentMedia.objects.filter(owner=request.user, upload_key=key) if key else None
        if previous is not None and (existing := previous.first()) is not None:
            if existing.upload_fingerprint != fingerprint:
                raise ValidationError({"upload_key": "This upload key belongs to a different file."})
            return Response(media_data(existing), status=200)
        if drafts.count() >= 24:
            raise ValidationError("Remove an unused upload before adding more media.")
        media = ContentMedia(
            owner=request.user, kind=data["kind"], upload_key=key, upload_fingerprint=fingerprint
        )
        try:
            if media.kind == "photo":
                try:
                    photo = clean_photo(data["file"])
                except (ValueError, OSError):
                    raise ValidationError({"file": "Choose a valid JPEG, PNG, WebP or GIF image."}) from None
                media.file.save("photo.jpg", photo, save=False)
                photo.seek(0)
                media.cover.save("preview.jpg", clean_photo(photo, max_dimension=640), save=False)
            else:
                clean_video(
                    data["file"],
                    media,
                    data["start"],
                    data.get("end", data["start"] + 90),
                    data["cover_time"],
                    look=data["video_filter"],
                    sticker=data["sticker"],
                    caption=data["video_caption"],
                    custom_cover=data.get("cover"),
                )
            with transaction.atomic():
                media.save()
        except IntegrityError:
            discard_media_files(media)
            existing = previous.first() if previous is not None else None
            if existing is None or existing.upload_fingerprint != fingerprint:
                raise
            return Response(media_data(existing), status=200)
        except Exception:
            discard_media_files(media)
            raise
        return Response(media_data(media), status=201)


class ContentMediaView(APIView):
    def get(self, request, media_id, cover=False):
        obj = get_object_or_404(ContentMedia, pk=media_id)
        if obj.post_id:
            get_object_or_404(visible_posts(request.user), pk=obj.post_id)
        elif obj.story_id:
            get_object_or_404(visible_stories(request.user), pk=obj.story_id)
        elif obj.owner_id != request.user.id or obj.created_at < timezone.now() - STAGING_AGE:
            get_object_or_404(ContentMedia.objects.none(), pk=media_id)
        if not cover and obj.kind == "video" and request.headers.get("Range"):
            from apps.social.playback import video_range

            if not obj.file:
                raise Http404
            return video_range(obj.file, request.headers["Range"])
        return media_response(obj, cover)

    @transaction.atomic
    def delete(self, request, media_id):
        get_object_or_404(staged(request.user).select_for_update(), pk=media_id).delete()
        return Response(status=204)


class ContentMediaDownloadView(APIView):
    def authorized_media(self, request):
        posts = visible_posts(request.user)
        stories = visible_stories(request.user)
        access = Q(kind="video") & (
            Q(post__in=posts.filter(allow_video_downloads=True))
            | Q(story__in=stories.filter(allow_video_downloads=True))
        )
        access |= Q(kind="photo") & (
            Q(post__in=posts.filter(allow_photo_downloads=True))
            | Q(story__in=stories.filter(allow_photo_downloads=True))
        )
        return ContentMedia.objects.filter(access)

    def head(self, request, media_id):
        get_object_or_404(self.authorized_media(request), pk=media_id)
        return HttpResponse(headers={"Cache-Control": "private, no-store"})

    def get(self, request, media_id):
        # Evaluate current permissions both before and after rendering the export.
        from apps.social.exports import export_response

        allowed = self.authorized_media(request)
        media = get_object_or_404(allowed.select_related("owner__profile"), pk=media_id)
        response = export_response(media)
        if not allowed.filter(pk=media.pk).exists():
            response.close()
            raise Http404
        return response


def media_response(obj, cover=False, *, attachment=False):
    field = obj.cover if cover else obj.file
    if not field:
        get_object_or_404(ContentMedia.objects.none(), pk=obj.pk)
    typ = "image/jpeg" if cover or obj.kind == "photo" else "video/mp4"
    try:
        response = FileResponse(
            field.open("rb"),
            content_type=typ,
            as_attachment=attachment,
            filename="sankofa-video.mp4" if attachment else "",
        )
    except FileNotFoundError:
        raise Http404 from None
    if not cover and obj.kind == "video":
        response["Accept-Ranges"] = "bytes"
    response["Cache-Control"] = "private, no-store"
    response["X-Content-Type-Options"] = "nosniff"
    return response
