"""Serve authenticated video byte ranges without buffering the whole clip."""

import re
from hashlib import sha256

from asgiref.sync import sync_to_async
from django.http import FileResponse, HttpResponse, StreamingHttpResponse
from rest_framework.exceptions import NotFound

BYTE_RANGE = re.compile(r"bytes=([0-9]{0,12})-([0-9]{0,12})")


def private_media_response(request, field, content_type, filename, *, as_attachment=False):
    if not field:
        raise NotFound()
    try:
        size = field.size
    except FileNotFoundError:
        raise NotFound() from None
    # Uploaded storage names are immutable. Hash the storage name so it is
    # never revealed to the caller.
    etag = '"' + sha256(f"{field.name}:{size}".encode()).hexdigest() + '"'
    headers = {
        "Accept-Ranges": "bytes",
        "Cache-Control": "private, no-store",
        "X-Content-Type-Options": "nosniff",
        "ETag": etag,
    }
    if request.method == "HEAD":
        return HttpResponse(content_type=content_type, headers={**headers, "Content-Length": size})
    byte_range = request.headers.get("Range")
    if byte_range and request.headers.get("If-Range", etag) == etag:
        return video_range(field, byte_range, content_type=content_type, total=size, extra=headers)
    try:
        return FileResponse(
            field.open("rb"),
            as_attachment=as_attachment,
            filename=filename,
            content_type=content_type,
            headers={**headers, "Content-Length": size},
        )
    except FileNotFoundError:
        raise NotFound() from None


def video_range(field, header, *, content_type="video/mp4", total=None, extra=None):
    if total is None:
        try:
            total = field.size
        except FileNotFoundError:
            raise NotFound() from None
    match = BYTE_RANGE.fullmatch(header)
    if match and total:
        first, last = match.groups()
        if first:
            start, end = int(first), min(int(last), total - 1) if last else total - 1
        elif last and int(last):
            start, end = max(total - int(last), 0), total - 1
        else:
            start, end = 1, 0
    else:
        start, end = 1, 0
    headers = {
        "Accept-Ranges": "bytes",
        "Cache-Control": "private, no-store",
        "X-Content-Type-Options": "nosniff",
        **(extra or {}),
    }
    if start > end:
        return HttpResponse(status=416, headers={**headers, "Content-Range": f"bytes */{total}"})
    length = end - start + 1
    try:
        if hasattr(field.storage, "open_range"):
            source = field.storage.open_range(field.name, start, end)
        else:
            source = field.open("rb")
            source.seek(start)
    except FileNotFoundError:
        raise NotFound() from None

    async def chunks():
        remaining = length
        try:
            while remaining:
                data = await sync_to_async(source.read)(min(128 * 1024, remaining))
                if not data:
                    break
                remaining -= len(data)
                yield data
        finally:
            await sync_to_async(source.close)()

    response = StreamingHttpResponse(
        chunks(),
        status=206,
        content_type=content_type,
        headers={
            **headers,
            "Content-Range": f"bytes {start}-{end}/{total}",
            "Content-Length": length,
        },
    )
    # Also close when a client cancels before requesting a first chunk.
    response._resource_closers.append(source.close)
    return response
