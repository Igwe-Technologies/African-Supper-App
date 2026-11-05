"""Apply the repository's approved logo to the generated Android launcher resources."""

from pathlib import Path
from xml.etree import ElementTree as ET

from PIL import Image

root = Path(__file__).resolve().parents[1] / "mobile"
resources = root / "android/app/src/main/res"
with Image.open(root / "assets/branding/sankofa-connect.png") as source:
    for density, size in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
        target = resources / f"mipmap-{density}" / "ic_launcher.png"
        target.parent.mkdir(exist_ok=True)
        source.resize((size, size), Image.Resampling.LANCZOS).save(target)
        with Image.open(target) as result:
            assert result.size == (size, size)
manifest = resources.parent / "AndroidManifest.xml"
namespace = "http://schemas.android.com/apk/res/android"
ET.register_namespace("android", namespace)
tree = ET.parse(manifest)
app = tree.getroot().find("application")
app.set(f"{{{namespace}}}label", "Sankofa Connect")
app.set(f"{{{namespace}}}icon", "@mipmap/ic_launcher")
app.set(f"{{{namespace}}}roundIcon", "@mipmap/ic_launcher")
tree.write(manifest, encoding="utf-8", xml_declaration=True)
