"""Decode photos and re-encode pixels only: no EXIF, GPS or original filename."""

import io
import math
import wave

from django.core.files.uploadedfile import SimpleUploadedFile
from PIL import Image, ImageOps


def clean_photo(upload, max_dimension=1600):
    with Image.open(upload) as image:
        if image.format not in {"JPEG", "PNG", "WEBP", "GIF"} or image.width * image.height > 20_000_000:
            raise ValueError("Invalid image.")
        image.verify()
    upload.seek(0)
    with Image.open(upload) as image:
        pixels = ImageOps.exif_transpose(image).convert("RGB")
        pixels.thumbnail((max_dimension, max_dimension))
        pixels.info.clear()
        output = io.BytesIO()
        pixels.save(output, format="JPEG", quality=82, optimize=True)
    return SimpleUploadedFile("photo.jpg", output.getvalue(), content_type="image/jpeg")


def validate_recorded_wave(upload):
    """Validate actual PCM data and duration instead of trusting client hints."""
    try:
        with wave.open(upload, "rb") as recording:
            if recording.getnchannels() not in {1, 2} or recording.getsampwidth() != 2:
                raise ValueError("Use a mono or stereo 16-bit voice recording.")
            rate = recording.getframerate()
            frames = recording.getnframes()
            if rate < 8000 or rate > 48000 or not 0 < frames <= rate * 60:
                raise ValueError("Voice recordings must be between 0 and 60 seconds.")
            expected = frames * recording.getnchannels() * recording.getsampwidth()
            if len(recording.readframes(frames)) != expected:
                raise ValueError("Incomplete voice recording.")
            return math.ceil(frames / rate)
    except (wave.Error, EOFError) as exc:
        raise ValueError("Invalid WAV recording.") from exc
    finally:
        upload.seek(0)
