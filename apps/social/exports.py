"""Render attribution into exported copies without touching the originals."""

import io
import shutil
import subprocess
import tempfile
from pathlib import Path

from django.http import FileResponse, Http404
from PIL import Image, ImageDraw, ImageFont
from rest_framework.exceptions import ValidationError

from apps.core.branding import BRAND, MARK, NAME


def watermark(username):
    """Use raster text and a bundled logo so untrusted input never enters FFmpeg filters."""
    background = "#" + BRAND["colors"]["textPrimary"]
    font_path = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
    try:
        title = ImageFont.truetype(font_path, 50)
        byline = ImageFont.truetype(font_path, 30)
    except OSError:
        title = ImageFont.load_default(size=50)
        byline = ImageFont.load_default(size=30)
    name = f"@{username}"
    width = int(max(title.getlength(NAME), byline.getlength(name))) + 148
    badge = Image.new("RGBA", (width, 116))
    drawer = ImageDraw.Draw(badge)
    drawer.rounded_rectangle((0, 0, width - 1, 115), radius=20, fill=background + "ED")
    with Image.open(MARK) as source:
        icon = source.convert("RGBA").resize((84, 84), Image.Resampling.LANCZOS)
        badge.alpha_composite(icon, (16, 16))
    drawer.text((112, 35), NAME, fill="white", font=title, anchor="lm")
    drawer.text((112, 82), name, fill="white", font=byline, anchor="lm")
    return badge


def photo_export(source, badge):
    output = io.BytesIO()
    with Image.open(source) as decoded:
        image = decoded.convert("RGBA")
    width = max(1, int(min(image.width * 0.37, image.height * 0.7 * badge.width / badge.height)))
    stamp = badge.resize((width, max(1, round(width * badge.height / badge.width))), Image.Resampling.LANCZOS)
    margin = int(min(image.size) * 0.025)
    image.alpha_composite(stamp, (image.width - width - margin, max(0, image.height - stamp.height - margin)))
    image.convert("RGB").save(output, "JPEG", quality=88, optimize=True)
    output.seek(0)
    return output


def video_export(source, badge):
    from imageio_ffmpeg import get_ffmpeg_exe, read_frames

    output = tempfile.TemporaryFile()
    try:
        with tempfile.TemporaryDirectory(prefix="echo-export-") as directory:
            root = Path(directory)
            raw = root / "video.mp4"
            target = root / "export.mp4"
            artwork = root / "attribution.png"
            with raw.open("wb") as sink:
                shutil.copyfileobj(source, sink)
            probe = read_frames(str(raw))
            try:
                metadata = next(probe)
            finally:
                probe.close()
            frame_width, frame_height = metadata["size"]
            width = max(
                1, min(round(frame_width * 0.38), round(frame_height * 0.32 * badge.width / badge.height))
            )
            badge.resize(
                (width, max(1, round(width * badge.height / badge.width))), Image.Resampling.LANCZOS
            ).save(artwork)
            # Short clips also show both positions when they have sufficient frames.
            interval = max(0.05, min(4, metadata["duration"] / 2))
            first_corner = f"lt(mod(t,{2 * interval:.3f}),{interval:.3f})"
            motion = (
                "[0:v][1:v]overlay="
                f"x='if({first_corner},W-w-W*0.025,W*0.025)':"
                f"y='if({first_corner},H-h-H*0.025,H*0.025)'[out]"
            )
            subprocess.run(
                [
                    get_ffmpeg_exe(),
                    "-nostdin",
                    "-loglevel",
                    "error",
                    "-y",
                    "-abort_on",
                    "empty_output",
                    "-protocol_whitelist",
                    "file,pipe",
                    "-threads",
                    "1",
                    "-i",
                    str(raw),
                    "-i",
                    str(artwork),
                    "-filter_complex_threads",
                    "1",
                    "-filter_complex",
                    motion,
                    "-map",
                    "[out]",
                    "-map",
                    "0:a:0?",
                    "-map_metadata",
                    "-1",
                    "-map_chapters",
                    "-1",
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
                    "copy",
                    "-movflags",
                    "+faststart",
                    "-t",
                    "90.1",
                    str(target),
                ],
                check=True,
                timeout=75,
                capture_output=True,
            )
            with target.open("rb") as content:
                shutil.copyfileobj(content, output)
            output.seek(0)
            return output
    except Exception:
        output.close()
        raise


def export_response(media):
    from apps.social.media import MediaBusy, video_slots

    photo = media.kind == "photo"
    if not photo and not video_slots.acquire(blocking=False):
        raise MediaBusy()
    try:
        badge = watermark(media.owner.profile.username)
        with media.file.open("rb") as source:
            if photo:
                # Cloud storage returns a stream that Pillow cannot rewind.
                source = io.BytesIO(source.read())
            output = photo_export(source, badge) if photo else video_export(source, badge)
    except FileNotFoundError:
        raise Http404 from None
    except (OSError, subprocess.SubprocessError, ValueError, RuntimeError, StopIteration):
        raise ValidationError("Unable to prepare this media export. Please try again.") from None
    finally:
        if not photo:
            video_slots.release()
    response = FileResponse(
        output,
        filename=f"echo-{media.pk}.{'jpg' if photo else 'mp4'}",
        content_type="image/jpeg" if photo else "video/mp4",
        as_attachment=True,
    )
    response["Cache-Control"] = "private, no-store"
    response["X-Content-Type-Options"] = "nosniff"
    return response
