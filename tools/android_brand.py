"""Apply Echo identity to a generated Flutter Android, iOS or Web project."""

import argparse
import json
import plistlib
from html import escape
from pathlib import Path
from xml.etree import ElementTree as ET

from PIL import Image

root = Path(__file__).resolve().parents[1] / "mobile"
brand = json.loads((root / "assets/branding/echo.json").read_text())


def android(source):
    resources = root / "android/app/src/main/res"
    for density, size in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
        target = resources / f"mipmap-{density}" / "ic_launcher.png"
        target.parent.mkdir(exist_ok=True)
        source.resize((size, size), Image.Resampling.LANCZOS).save(target)
    launcher = f"""<?xml version="1.0" encoding="utf-8"?>
<layer-list xmlns:android="http://schemas.android.com/apk/res/android">
    <item><shape><solid android:color="#{brand['colors']['background']}" /></shape></item>
    <item><bitmap android:gravity="center" android:src="@mipmap/ic_launcher" /></item>
</layer-list>
"""
    for path in resources.glob("drawable*/launch_background.xml"):
        path.write_text(launcher)
    manifest = resources.parent / "AndroidManifest.xml"
    namespace = "http://schemas.android.com/apk/res/android"
    ET.register_namespace("android", namespace)
    tree = ET.parse(manifest)
    app = tree.getroot().find("application")
    app.set(f"{{{namespace}}}label", brand["name"])
    app.set(f"{{{namespace}}}icon", "@mipmap/ic_launcher")
    app.set(f"{{{namespace}}}roundIcon", "@mipmap/ic_launcher")
    tree.write(manifest, encoding="utf-8", xml_declaration=True)


def ios(source):
    directory = root / "ios/Runner"
    path = directory / "Info.plist"
    info = plistlib.loads(path.read_bytes())
    info["CFBundleDisplayName"] = brand["name"]
    info["CFBundleName"] = brand["name"]
    info["NSCameraUsageDescription"] = "Echo uses the camera when you choose to take a photo or video."
    info["NSMicrophoneUsageDescription"] = "Echo uses the microphone for voice messages and recording video."
    info["NSPhotoLibraryUsageDescription"] = "Echo reads photos and videos you choose to share."
    info["NSPhotoLibraryAddUsageDescription"] = "Echo saves a copy when you choose to download media."
    info["NSContactsUsageDescription"] = "Echo matches phone contacts only when you request it."
    schemes = info.setdefault("CFBundleURLTypes", [])
    if not any("sankofa" in scheme.get("CFBundleURLSchemes", []) for scheme in schemes):
        schemes.append({"CFBundleTypeRole": "Editor", "CFBundleURLSchemes": ["sankofa"]})
    info["FlutterDeepLinkingEnabled"] = False
    path.write_bytes(plistlib.dumps(info, sort_keys=False))
    launch = directory / "Assets.xcassets/LaunchImage.imageset"
    for icon in json.loads((launch / "Contents.json").read_text())["images"]:
        size = 100 * int(icon["scale"].rstrip("x"))
        source.resize((size, size), Image.Resampling.LANCZOS).save(launch / icon["filename"])

    icons = directory / "Assets.xcassets/AppIcon.appiconset"
    for icon in json.loads((icons / "Contents.json").read_text())["images"]:
        if "filename" not in icon:
            continue
        size = round(float(icon["size"].split("x")[0]) * float(icon["scale"].rstrip("x")))
        source.convert("RGB").resize((size, size), Image.Resampling.LANCZOS).save(icons / icon["filename"])


def web(source):
    directory = root / "web"
    manifest = directory / "manifest.json"
    data = json.loads(manifest.read_text())
    data.update(name=brand["name"], short_name=brand["name"], description=brand["tagline"])
    data.update(
        background_color="#" + brand["colors"]["background"], theme_color="#" + brand["colors"]["primary"]
    )
    manifest.write_text(json.dumps(data, indent=2) + "\n")
    index = directory / "index.html"
    text = index.read_text()
    text = text.replace("<title>sankofa_connect</title>", f"<title>{escape(brand['name'])}</title>")
    text = text.replace('content="sankofa_connect"', f'content="{escape(brand["name"])}"')
    text = text.replace('content="A new Flutter project."', f'content="{escape(brand["tagline"])}"')
    index.write_text(text)
    for entry in data["icons"]:
        size = int(entry["sizes"].split("x")[0])
        source.resize((size, size), Image.Resampling.LANCZOS).save(directory / entry["src"])
    source.resize((32, 32), Image.Resampling.LANCZOS).save(directory / "favicon.png")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--platform", choices=["android", "ios", "web"], default="android")
    with Image.open(root / brand["mark"]) as image:
        {"android": android, "ios": ios, "web": web}[parser.parse_args().platform](image)
