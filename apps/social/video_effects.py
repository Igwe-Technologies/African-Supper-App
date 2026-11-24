"""Compose allowlisted video looks and render a bounded caption/sticker image."""

from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

VIDEO_FILTERS = {
    "original": "",
    "mono": "hue=s=0",
    "vivid": "eq=saturation=1.35:contrast=1.06",
    "soft": "eq=saturation=0.80:brightness=0.05:contrast=0.93",
}
VIDEO_STICKERS = {
    "none": ("", ""),
    "heart": ("♥", "#ff567b"),
    "star": ("★", "#ffca53"),
    "sparkle": ("✦", "#82e9d1"),
}
FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
WIDTH, HEIGHT = 600, 192


def artwork(caption, sticker, target: Path):
    image = Image.new("RGBA", (WIDTH, HEIGHT))
    draw = ImageDraw.Draw(image)
    try:
        font = ImageFont.truetype(FONT, size=32)
        icon_font = ImageFont.truetype(FONT, size=52)
    except OSError:
        font = ImageFont.load_default(size=32)
        icon_font = font
    if sticker != "none":
        glyph, color = VIDEO_STICKERS[sticker]
        try:
            draw.text(
                (WIDTH / 2, 45),
                glyph,
                fill=color,
                font=icon_font,
                anchor="mm",
                stroke_width=2,
                stroke_fill="#20252a",
            )
        except UnicodeError:
            draw.regular_polygon((WIDTH / 2, 45, 24), 5, rotation=18, fill=color)
    if caption:

        def wrap(font):
            lines, current = [], ""
            for char in caption:
                if current and draw.textlength(current + char, font=font) > WIDTH - 48:
                    lines.append(current.strip())
                    current = ""
                if char != " " or current:
                    current += char
            if current:
                lines.append(current.strip())
            return lines

        lines = wrap(font)
        if len(lines) > 3:
            font = (
                font.font_variant(size=24)
                if hasattr(font, "font_variant")
                else ImageFont.load_default(size=24)
            )
            lines = wrap(font)
        step = font.size + 3
        top = HEIGHT - step * len(lines) - 20
        draw.rounded_rectangle((6, top, WIDTH - 6, HEIGHT - 4), radius=20, fill=(11, 17, 23, 210))
        for index, line in enumerate(lines):
            draw.text((WIDTH / 2, top + 9 + step * (index + 0.5)), line, font=font, fill="white", anchor="mm")
    image.save(target)
