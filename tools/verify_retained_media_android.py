"""Check exact signed Echo APKs with synthetic private chat media."""

import array
import base64
import hashlib
import io
import math
import os
import re
import secrets
import shlex
import subprocess
import time
import uuid
import wave
import xml.etree.ElementTree as ET
from pathlib import Path
from tempfile import TemporaryDirectory

import requests
from PIL import Image

API = "https://sankofa-connect-api.onrender.com/api/v1/"
PACKAGE = "org.sankofa.sankofa_connect"
SENDER = "Echo Offline QA Sender"
VIEWER = "Echo Offline QA Reader"


def command(*parts, binary=False, limit=25, check=True):
    result = subprocess.run(parts, capture_output=True, timeout=limit, check=False)
    if result.returncode and check:
        # Arguments to input text may contain the synthetic password.
        raise RuntimeError(f"{parts[0]} returned {result.returncode}")
    return result.stdout if binary else result.stdout.decode(errors="replace")


def adb(*parts, **options):
    return command("adb", *parts, **options)


def poll(label, action, seconds=55):
    until = time.monotonic() + seconds
    while time.monotonic() < until:
        try:
            result = action()
            if isinstance(result, ET.Element) or result:
                return result
        except (ET.ParseError, subprocess.TimeoutExpired):
            pass
        time.sleep(0.5)
    raise RuntimeError(f"Timed out waiting for {label}")


def view():
    destination = "/data/local/tmp/echo-qa-window.xml"
    adb("shell", "rm", "-f", destination)
    if "dumped to" not in adb("shell", "uiautomator", "dump", destination, check=False, limit=12):
        return []
    xml = adb("exec-out", "cat", destination, check=False, binary=True)
    try:
        return list(ET.fromstring(xml).iter("node"))
    except ET.ParseError:
        return []


def matches(node, label, exact):
    fields = (node.get("content-desc", ""), node.get("text", ""), node.get("hint", ""))
    return any(label == field.strip() if exact else label in field for field in fields)


def node_for(label, exact=False):
    candidates = [node for node in view() if matches(node, label, exact)]
    candidates.sort(key=lambda node: node.get("clickable") != "true")
    return next((node for node in candidates if bounds(node)), None)


def bounds(node):
    box = tuple(map(int, re.findall(r"[0-9]+", node.get("bounds", ""))))
    return box if len(box) == 4 else None


def tap_node(node):
    left, top, right, bottom = bounds(node)
    assert right > left and bottom > top, "Target is outside the visible screen"
    adb("shell", "input", "tap", str((left + right) // 2), str((top + bottom) // 2))


def tap(label, exact=False, seconds=55):
    tap_node(poll(label, lambda: node_for(label, exact), seconds))


def back():
    adb("shell", "input", "keyevent", "4")


def swipe(direction):
    screen = adb("shell", "wm", "size")
    width, height = map(int, re.findall(r"([0-9]+)x([0-9]+)", screen)[-1])
    low, high = int(height * 0.35), int(height * 0.77)
    start, end = (high, low) if direction == "down" else (low, high)
    adb(
        "shell",
        "input",
        "swipe",
        str(width // 2),
        str(start),
        str(width // 2),
        str(end),
        "400",
    )


def find_in_list(label):
    for direction in ("down", "up"):
        for _ in range(5):
            hit = node_for(label, False)
            if hit is not None:
                tap_node(hit)
                return
            swipe(direction)
    raise RuntimeError(f"Could not find {label} in the list")


def foreground():
    activities = adb("shell", "dumpsys", "activity", "activities", check=False)
    focused = [
        line.strip()
        for line in activities.splitlines()
        if re.search(r"(mResumedActivity|topResumedActivity|ResumedActivity)\s*[:=]", line)
    ]
    return " ".join(focused)


def offline():
    adb("shell", "cmd", "connectivity", "airplane-mode", "enable", check=False)
    if adb("shell", "settings", "get", "global", "airplane_mode_on").strip() != "1":
        adb("shell", "settings", "put", "global", "airplane_mode_on", "1")
        adb(
            "shell",
            "am",
            "broadcast",
            "-a",
            "android.intent.action.AIRPLANE_MODE",
            "--ez",
            "state",
            "true",
            check=False,
        )
    adb("shell", "svc", "wifi", "disable")
    adb("shell", "svc", "data", "disable")
    poll(
        "airplane mode with no default network",
        lambda: adb("shell", "settings", "get", "global", "airplane_mode_on").strip() == "1"
        and "Active default network: none" in adb("shell", "dumpsys", "connectivity"),
        30,
    )


def launch():
    output = adb("shell", "am", "start", "-W", "-n", f"{PACKAGE}/.MainActivity", limit=45)
    assert "Status: ok" in output, "Echo did not open"
    poll("Echo to be in the foreground", lambda: PACKAGE in foreground(), 20)


def sign_in(account):
    def login_fields():
        nodes = view()
        fields = [node for node in nodes if node.get("class") == "android.widget.EditText"][:2]
        if len(fields) == 2:
            return fields
        skip = next((node for node in nodes if matches(node, "Skip", True) and bounds(node)), None)
        if skip is not None:
            tap_node(skip)
        return None

    form = poll("Echo email and password fields after onboarding", login_fields, 100)
    tap_node(form[0])
    adb("shell", "input", "text", account["email"])
    followup = [n for n in view() if n.get("class") == "android.widget.EditText"]
    if len(followup) >= 2:
        tap_node(followup[1])
    else:
        adb("shell", "input", "keyevent", "61")
    adb("shell", "input", "text", account["password"])
    input_method = adb("shell", "dumpsys", "input_method")
    if any(flag in input_method for flag in ("mInputShown=true", "mIsInputViewShown=true")):
        back()
    tap("Sign in", exact=True)
    poll("the Chats screen", lambda: node_for("Chats"), 110)


def contains_color(color):
    data = adb("exec-out", "screencap", "-p", binary=True)
    image = Image.open(io.BytesIO(data)).convert("RGB")
    image.thumbnail((200, 400))
    return sum(color(red, green, blue) for red, green, blue in image.getdata()) > 1300


def start_media_control(tooltip, references, offset_dp):
    nodes = view()
    named = next((node for node in nodes if matches(node, tooltip, True) and bounds(node)), None)
    if named is not None:
        tap_node(named)
        return
    reference = next((node for node in nodes if references(node) and bounds(node)), None)
    assert reference is not None, f"Could not locate the playback position for {tooltip}"
    left, top, _, bottom = bounds(reference)
    y = (top + bottom) // 2
    adjacent = [
        node
        for node in nodes
        if node.get("clickable") == "true"
        and (box := bounds(node))
        and box[0] < box[2] <= left
        and box[1] < y < box[3]
    ]
    if adjacent:
        tap_node(max(adjacent, key=lambda node: bounds(node)[2]))
        return
    density = int(re.findall(r"[0-9]+", adb("shell", "wm", "density"))[-1])
    adb("shell", "input", "tap", str(left - round(offset_dp * density / 160)), str(y))


def voice_advanced():
    pid = adb("shell", "pidof", PACKAGE, check=False).strip()
    if pid:
        audio = adb("shell", "dumpsys", "audio")
        if any(
            re.search(rf"/{pid}\b.+state:\s*(started|playing)\b", line, re.I) for line in audio.splitlines()
        ):
            return True
    return any(
        re.search(r"Voice message\s+0:(0[1-9]|[1-5][0-9])", node.get("content-desc", "")) for node in view()
    )


def choose_local_copy():
    tap("Save or open a copy")
    poll(
        "Android's chooser for the local file",
        lambda: re.search(r"(Chooser|Resolver)Activity", foreground()),
        25,
    )
    back()
    poll("returning to the attachment viewer", lambda: node_for("Attachment", True), 12)


def play_attachment(kind):
    if kind == "image":
        poll(
            "the decoded blue QA picture",
            lambda: contains_color(lambda r, g, b: r < 65 and 55 < g < 120 and b > 225),
        )
    elif kind == "voice_note":
        voice_label = poll("the voice message row", lambda: node_for("Voice message"), 10)
        voice_button = node_for("Play voice message", True)
        if voice_button is not None:
            tap_node(voice_button)
        else:
            _, top, _, bottom = bounds(voice_label)
            density = int(re.findall(r"[0-9]+", adb("shell", "wm", "density"))[-1])
            # The attachment viewer uses 24dp list padding, 4dp card margin,
            # 8dp inner padding and a 48dp button.
            adb("shell", "input", "tap", str(round(60 * density / 160)), str((top + bottom) // 2))
        try:
            poll("the native audio position advancing", voice_advanced, 22)
        except RuntimeError:
            for node in view():
                desc = " ".join(node.get(k, "") for k in ("text", "content-desc", "hint"))
                if re.search(r"voice|audio|[0-9]:[0-9]{2}|retry|file unavailable", desc, re.I):
                    print("Audio screen:", desc.replace("\n", " ")[:160], bounds(node), flush=True)
            audio_logs = adb(
                "logcat",
                "-d",
                "-t",
                "350",
                "AudioTrack:W",
                "AudioFlinger:W",
                "MediaPlayerNative:W",
                "MediaCodec:W",
                "*:S",
                check=False,
            )
            print("Audio errors:", audio_logs[-2600:], flush=True)
            raise
    elif kind == "video":
        tap("Play video", exact=True)
        poll(
            "the decoded purple video frame",
            lambda: contains_color(lambda r, g, b: r > 125 and g < 70 and b > 165),
        )
        start_media_control("Play", lambda node: node.get("class") == "android.widget.SeekBar", 24)
        poll(
            "the later green video frame",
            lambda: contains_color(lambda r, g, b: r < 65 and g > 170 and b < 105),
            14,
        )
    elif kind == "document":
        choose_local_copy()
    print(f"PASS {kind}", flush=True)


def downloads():
    def you_tab():
        return next(
            (
                node
                for node in view()
                if bounds(node) and re.search(r"\bYou\s+Tab\s+5 of 5\b", node.get("content-desc", ""))
            ),
            None,
        )

    # A restore can briefly rebuild the app just after the first frame.
    for _ in range(3):
        tap_node(poll("the You navigation destination", you_tab, 30))
        try:
            poll(
                "the You account settings",
                lambda: node_for("Family Link", True) or node_for("Account and security", True),
                12,
            )
            break
        except RuntimeError:
            continue
    else:
        raise RuntimeError("Could not open You after restoring the Echo session")
    find_in_list("Chat downloads")
    poll("Chat downloads", lambda: node_for("Chat downloads", True))


def check_saved(files):
    playback_failures = []
    for kind, name in files:
        find_in_list(name)
        poll("attachment viewer", lambda: node_for("Attachment", True))
        ready = poll(
            "offline availability or its download control",
            lambda: node_for("Available offline", True) or node_for("Keep offline", True),
            12,
        )
        if matches(ready, "Keep offline", True):
            tap_node(ready)
        poll(
            "offline bytes verified by the attachment viewer",
            lambda: node_for("Available offline", True),
            35,
        )
        print(f"PASS offline copy {kind}", flush=True)
        try:
            play_attachment(kind)
        except (AssertionError, RuntimeError) as error:
            print(f"Playback check failed for {kind}: {error}", flush=True)
            playback_failures.append(kind)
        for _ in range(3):
            if node_for("Chat downloads", True) is not None:
                break
            back()
        poll("Chat downloads", lambda: node_for("Chat downloads", True), 18)
    return playback_failures


def cleanup(client, accounts, messages):
    for account in reversed(accounts):
        try:
            login = call(
                client,
                "POST",
                "auth/email/login/",
                {
                    "email": account["email"],
                    "password": account["password"],
                    "device_id": account["device_id"],
                    "platform": "web",
                },
            )
            token = login["access"]
            if account["display_name"] == SENDER:
                for message in messages:
                    call(
                        client,
                        "DELETE",
                        f"messaging/messages/{message}/",
                        token=token,
                        output="status",
                    )
            call(
                client,
                "POST",
                "auth/account/deactivate/",
                {"password": account["password"]},
                token,
            )
            print(
                (
                    "Removed synthetic attachments and deactivated the test account"
                    if account["display_name"] == SENDER
                    else "Deactivated the test reader"
                ),
                flush=True,
            )
        except (RuntimeError, requests.RequestException, KeyError):
            print(
                f"::warning::Synthetic test cleanup needs checking for {account['email']}",
                flush=True,
            )


def call(client, method, path, data=None, token=None, files=None, output="json"):
    target = path.removeprefix(API).removeprefix("/api/v1/")
    if target.startswith(("/", "http")) or ".." in target:
        raise RuntimeError("The test attachment did not belong to Echo's API origin")
    headers = {"Authorization": f"Bearer {token}"} if token else {}
    response = client.request(
        method,
        API + target,
        headers=headers,
        json=data if files is None else None,
        data=data if files else None,
        files=files,
        timeout=(15, 100),
    )
    if not 200 <= response.status_code < 300:
        raise RuntimeError(f"{method} {target.split('/')[0]} returned {response.status_code}")
    if output == "bytes":
        return response.content
    return response.json() if output == "json" else response.status_code


def new_account(client, label):
    random_id = secrets.token_hex(8)
    account = {
        "email": f"echo-upgrade-{random_id}@example.test",
        "password": f"EchoQa9{secrets.token_hex(16)}@",
        "device_id": str(uuid.uuid4()),
        "display_name": label,
    }
    # Avoid logging the password value; register only non-sensitive mask tokens.
    print("::add-mask::EchoQa9", flush=True)
    print("::add-mask::@", flush=True)
    return account, call(
        client,
        "POST",
        "auth/email/register/",
        {**account, "platform": "web", "request_id": str(uuid.uuid4())},
    )


def fixtures(directory):
    picture = directory / "echo-qa-picture.jpg"
    Image.new("RGB", (480, 340), (48, 92, 252)).save(picture, quality=92)
    recording = directory / "echo-qa-voice.wav"
    samples = array.array(
        "h",
        (int(3200 * math.sin(2 * math.pi * 440 * n / 16000)) for n in range(16000 * 12)),
    )
    with wave.open(str(recording), "wb") as out:
        out.setparams((1, 2, 16000, 0, "NONE", "not compressed"))
        out.writeframes(samples.tobytes())
    clip = directory / "echo-qa-video.mp4"
    clip.write_bytes(base64.b64decode(Path(__file__).with_name("echo_qa_clip_base64.txt").read_bytes()))
    document = directory / "echo-qa-document.txt"
    document.write_text("Echo offline upgrade test. Synthetic file.", encoding="utf-8")
    return [
        ("image", picture, "image/jpeg"),
        ("voice_note", recording, "audio/wav"),
        ("video", clip, "video/mp4"),
        ("document", document, "text/plain"),
    ]


def create_fixture_chat(client, accounts, messages, directory):
    for name in (VIEWER, SENDER):
        account, result = new_account(client, name)
        accounts.append(account)
        account["id"] = result.get("user", result)["id"]
        account["access"] = result["access"]
    reader, sender = accounts
    for owner, contact in ((reader, sender), (sender, reader)):
        call(
            client,
            "POST",
            "contacts/",
            {"user_id": contact["id"], "alias": contact["display_name"]},
            owner["access"],
        )
    conversation = call(
        client,
        "POST",
        "messaging/conversations/",
        {"user_id": reader["id"]},
        sender["access"],
    )
    results = []
    for kind, file, mime in fixtures(directory):
        with file.open("rb") as blob:
            sent = call(
                client,
                "POST",
                f"messaging/conversations/{conversation['id']}/messages/attachment/",
                {"message_type": kind, "client_id": str(uuid.uuid4())},
                sender["access"],
                files={"file": (file.name, blob, mime)},
            )
        messages.append(sent["id"])
        attachment = sent["attachment"]
        data = call(
            client,
            "GET",
            attachment["file_url"],
            token=reader["access"],
            output="bytes",
        )
        assert len(data) == attachment["file_size"], "Fixture download size differs"
        print(
            f"READY {kind} {len(data)} bytes SHA-256 {hashlib.sha256(data).hexdigest()}",
            flush=True,
        )
        results.append((kind, attachment["file_name"]))
    return results


def install_time(build):
    info = adb("shell", "dumpsys", "package", PACKAGE)
    assert f"versionCode={build}" in info.split(), f"Expected build {build}"
    match = re.search(r"firstInstallTime=(.*)", info)
    assert match, "Android did not record the original install time"
    return match[1]


def cold_boot():
    old_boot = adb("shell", "cat", "/proc/sys/kernel/random/boot_id").strip()
    pid = int(os.environ["ECHO_QA_EMULATOR_PID"])

    def closed():
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return True
        return False

    adb("shell", "sync")
    adb("emu", "kill")
    poll("the emulator process to stop", closed, 35)
    args = shlex.split(os.environ["ECHO_QA_EMULATOR_COMMAND"])
    with Path("emulator.log").open("ab") as log:
        emulator = subprocess.Popen(args, stdout=log, stderr=subprocess.STDOUT)

    def new_boot():
        assert emulator.poll() is None, "The emulator exited during cold boot"
        completed = adb("shell", "getprop", "sys.boot_completed", check=False).strip()
        if completed != "1":
            return False
        boot_id = adb("shell", "cat", "/proc/sys/kernel/random/boot_id", check=False).strip()
        return boot_id and boot_id != old_boot

    poll("a full cold boot of the same Android device", new_boot, 150)
    adb("shell", "input", "keyevent", "224")
    adb("shell", "wm", "dismiss-keyguard", check=False)
    adb("shell", "input", "keyevent", "82")
    return emulator


def verify(client, accounts, messages, directory):
    def api_ready():
        try:
            return client.get(API + "health/", timeout=12).ok
        except requests.RequestException:
            return False

    poll("the Echo API", api_ready, 110)
    files = create_fixture_chat(client, accounts, messages, directory)
    adb("install", "--no-streaming", "build-116.apk", limit=90)
    first_installed = install_time(116)
    launch()
    sign_in(accounts[0])
    tap(SENDER, seconds=90)
    for kind, name in files:
        find_in_list(name)
        choose_local_copy()
        back()
        print(f"Saved through Build 116: {kind}", flush=True)
    back()
    print("Build 116 saved all four files from its normal chat UI", flush=True)

    offline()
    adb("shell", "am", "force-stop", PACKAGE)
    adb("install", "-r", "--no-streaming", "candidate.apk", limit=90)
    assert first_installed == install_time(119), "Android replaced the installation"
    offline()
    launch()
    downloads()
    playback_failures = check_saved(files)
    print(
        "Build 119 reopened all four downloads in airplane mode after install-over",
        flush=True,
    )

    restarted_device = cold_boot()
    assert first_installed == install_time(119), "The cold boot did not preserve this installation"
    offline()
    launch()
    downloads()
    playback_failures.extend(check_saved(files))
    print("Build 119 reopened all four downloads after device reboot", flush=True)

    find_in_list("Clear temporary cache")
    for label in ("Clear temporary cache?", "Clear cache?"):
        if node_for(label, True) is not None:
            tap("Clear", exact=True)
            break
    playback_failures.extend(check_saved(files))
    print(
        "Build 119 reopened all four downloads after clearing temporary cache",
        flush=True,
    )
    assert restarted_device.poll() is None, "The emulator stopped during playback"
    assert not playback_failures, f"Playback checks failed: {', '.join(playback_failures)}"


def main():
    assert os.environ.get("CI") == "true", "Runs only in disposable Android CI"
    assert adb("shell", "getprop", "ro.kernel.qemu").strip() == "1", "Requires an emulator"
    with requests.Session() as client, TemporaryDirectory(prefix="echo-offline-qa-") as temp:
        accounts = []
        messages = []
        try:
            verify(client, accounts, messages, Path(temp))
        except Exception:
            print(f"Last focused Android window: {foreground()}", flush=True)
            crash = adb("logcat", "-b", "crash", "-d", check=False)
            for line in crash.splitlines():
                if any(
                    word in line
                    for word in (
                        "FATAL EXCEPTION",
                        "UnsatisfiedLinkError",
                        "org.sankofa",
                        "SIGSEGV",
                        " F DEBUG   :       #",
                    )
                ):
                    print(line[:225], flush=True)
            exits = adb("shell", "dumpsys", "activity", "exit-info", PACKAGE, check=False)
            for line in exits.splitlines():
                if "reason=" in line and "org.sankofa" in line:
                    print(line[:325], flush=True)
            print("Visible controls:", flush=True)
            for node in view():
                if node.get("class") != "android.widget.EditText":
                    labels = [node.get(key, "") for key in ("text", "content-desc")]
                    if any(labels):
                        print(
                            "  " + " | ".join(lab[:110] for lab in labels).replace("\n", " "),
                            flush=True,
                        )
            raise
        finally:
            cleanup(client, accounts, messages)


if __name__ == "__main__":
    main()
