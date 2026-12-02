"""Exercise account creation and password sign-in on a disposable Android emulator."""

import json
import re
import secrets
import subprocess
import time
import uuid
import xml.etree.ElementTree as ET
from urllib.error import HTTPError
from urllib.request import Request, urlopen

PKG = "org.sankofa.sankofa_connect"
BASE = "https://sankofa-connect-api.onrender.com/api/v1/"


def adb(*args):
    result = subprocess.run(["adb", *args], capture_output=True, timeout=25)
    if result.returncode:
        raise RuntimeError("Android test command failed")
    return result.stdout.decode(errors="replace")


def screen():
    filename = "/data/local/tmp/echo-test-screen.xml"
    if "dumped to" not in adb("shell", "uiautomator", "dump", filename):
        return []
    try:
        return list(ET.fromstring(adb("exec-out", "cat", filename)).iter("node"))
    except ET.ParseError:
        return []


def wait_for(description, lookup, seconds=120):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        value = lookup(screen())
        if value is not None:
            return value
        time.sleep(0.5)
    raise RuntimeError(f"Timed out waiting for {description}")


def label(nodes, name):
    return next(
        (n for n in nodes if any(name in n.get(k, "").splitlines() for k in ("text", "content-desc"))), None
    )


def tap(node):
    x1, y1, x2, y2 = map(int, re.findall(r"[0-9]+", node.get("bounds")))
    adb("shell", "input", "tap", str((x1 + x2) // 2), str((y1 + y2) // 2))


def press(name):
    tap(wait_for(name, lambda nodes: label(nodes, name)))


def type_credentials(email, password):
    def field(nodes, index):
        fields = [n for n in nodes if n.get("class") == "android.widget.EditText"]
        return fields[index] if len(fields) > index else None

    tap(wait_for("email field", lambda nodes: field(nodes, 0)))
    adb("shell", "input", "text", email)
    adb("shell", "input", "keyevent", "61")
    adb("shell", "input", "text", password)
    adb("shell", "input", "keyevent", "4")


def cleanup(email, password):
    def post(path, data, token=None):
        headers = {"Content-Type": "application/json"}
        if token:
            headers["Authorization"] = "Bearer " + token
        request = Request(BASE + path, data=json.dumps(data).encode(), headers=headers)
        with urlopen(request, timeout=100) as r:
            return json.loads(r.read() or b"{}")

    try:
        session = post(
            "auth/email/login/",
            {"email": email, "password": password, "device_id": uuid.uuid4().hex, "platform": "android"},
        )
    except HTTPError as error:
        if error.code in (400, 401):
            return
        raise
    post("auth/account/deactivate/", {"password": password}, session["access"])


def main():
    # Never clear a physical user's app data. Both resets concern only this CI emulator.
    assert adb("shell", "getprop", "ro.kernel.qemu").strip() == "1"
    email = "echo-android-" + uuid.uuid4().hex + "@example.com"
    password = "Qa9." + secrets.token_hex(16)
    try:
        for signup in (True, False):
            assert "Success" in adb("shell", "pm", "clear", PKG)
            adb("shell", "am", "start", "-W", "-n", PKG + "/.MainActivity")
            press("Skip")
            if signup:
                press("Create an account")
            type_credentials(email, password)
            press("Create account" if signup else "Sign in")
            if signup:
                press("Skip for now")
            wait_for("authenticated Chats tab", lambda nodes: label(nodes, "Chats"))
            print(
                ("Signup" if signup else "Password sign-in") + " reached Chats on the signed APK.", flush=True
            )
    finally:
        cleanup(email, password)


if __name__ == "__main__":
    main()
