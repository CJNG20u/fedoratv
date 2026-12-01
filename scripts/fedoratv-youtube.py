#!/usr/bin/python3 -I
# SPDX-FileCopyrightText: 2026 fedoratv contributors
# SPDX-License-Identifier: MIT
"""Private credential storage and metadata-only YouTube home feed."""
import contextlib
import fcntl
import hashlib
import http.client
import json
import os
import re
import stat
import sys
import tempfile
import time
from pathlib import Path
from urllib.parse import urlencode, urlsplit

ROOT = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share") / "fedoratv/youtube"
HOST = "www.youtube.com"
ORIGIN = "https://" + HOST
UA = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36"
MAX_COOKIES = 128 * 1024
MAX_RESPONSE = 4 * 1024 * 1024
REFRESH = 3600
VIDEO_ID = re.compile(r"[A-Za-z0-9_-]{11}")
DURATION = re.compile(r"(?:\d+:)?\d{1,2}:\d{2}")
SID_COOKIES = ("SAPISID", "__Secure-1PAPISID", "__Secure-3PAPISID")


class FeedError(Exception):
    pass


@contextlib.contextmanager
def locked():
    ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    info = ROOT.lstat()
    if stat.S_IMODE(info.st_mode) != 0o700 or not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid():
        raise FeedError("storage")
    with os.fdopen(os.open(ROOT / "lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600), "r+") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def read(name, limit):
    try:
        with os.fdopen(os.open(ROOT / name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as stream:
            info = os.fstat(stream.fileno())
            if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid()
                    or stat.S_IMODE(info.st_mode) != 0o600 or info.st_size > limit):
                raise FeedError("storage")
            return stream.read(limit + 1)
    except FileNotFoundError:
        return b""


def write(name, data):
    fd, filename = tempfile.mkstemp(dir=ROOT)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(data)
        os.replace(filename, ROOT / name)
    finally:
        Path(filename).unlink(missing_ok=True)


def read_state(name):
    return json.loads(read(name, MAX_RESPONSE) or b"{}")


def write_state(name, data):
    write(name, json.dumps(data).encode())


def parse_cookies(raw, now):
    if len(raw) > MAX_COOKIES:
        raise FeedError("invalid_cookies")
    lines = raw.decode("ascii", errors="replace").splitlines()
    if not lines or lines[0].strip() not in ("# Netscape HTTP Cookie File", "# HTTP Cookie File"):
        raise FeedError("invalid_cookies")
    cookies, expired, selected = {}, set(), [lines[0]]
    for line in lines[1:]:
        if line.startswith("#HttpOnly_"):
            line = line[len("#HttpOnly_"):]
        if not line or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) != 7:
            raise FeedError("invalid_cookies")
        domain, subdomains, path, secure, expires, name, value = parts
        domain = domain.removeprefix(".").lower()
        if domain != HOST and not (domain == "youtube.com" and subdomains == "TRUE"):
            continue
        if (not path.startswith("/") or not expires.isdecimal() or len(expires) > 12
                or not re.fullmatch(r"[A-Za-z0-9_\-]+", name)
                or not re.fullmatch(r"[\x21-\x3a\x3c-\x7e]+", value)):
            raise FeedError("invalid_cookies")
        browse_path = "/youtubei/v1/browse"
        if path != "/" and path != browse_path and not browse_path.startswith(path.rstrip("/") + "/"):
            continue
        if int(expires) and int(expires) <= now:
            expired.add(name)
        else:
            cookies[name] = value
            selected.append(line)
    if not cookies.get("LOGIN_INFO") or not any(cookies.get(name) for name in SID_COOKIES):
        if "LOGIN_INFO" in expired or expired.intersection(SID_COOKIES):
            raise FeedError("expired")
        raise FeedError("missing_auth")
    return cookies, ("\n".join(selected) + "\n").encode("ascii")


def request(method, path, headers, data=None):
    # Fixed TLS origin, no redirects or proxy forwarding of credentials.
    connection = http.client.HTTPSConnection(HOST, timeout=8)
    try:
        connection.request(method, path, body=data, headers=headers)
        response = connection.getresponse()
        if response.status in (401, 403):
            raise FeedError("rejected")
        if response.status != 200:
            raise FeedError("network")
        body = response.read(MAX_RESPONSE + 1)
        if len(body) > MAX_RESPONSE:
            raise FeedError("extraction")
        return body
    except (OSError, http.client.HTTPException):
        raise FeedError("network") from None
    finally:
        connection.close()


def web_client():
    # The public web bootstrap supplies the current web client version and API key.
    page = request("GET", "/", {"User-Agent": UA, "Accept-Language": "en-US,en;q=0.9"})
    version = re.search(rb'"INNERTUBE_CLIENT_VERSION"\s*:\s*"(2\.[0-9.]+)"', page)
    if not version:
        raise FeedError("extraction")
    key = re.search(rb'"INNERTUBE_API_KEY"\s*:\s*"([a-zA-Z0-9_-]+)"', page)
    return version[1].decode("ascii"), key[1].decode("ascii") if key else ""


def text(node):
    if not isinstance(node, dict):
        return ""
    for key in ("simpleText", "content", "text", "badgeText"):
        if isinstance(node.get(key), str):
            return node[key]
    return "".join(str(run.get("text", "")) for run in node.get("runs", []) if isinstance(run, dict))


def nodes(root):
    pending = [root]
    while pending:
        node = pending.pop()
        if isinstance(node, dict):
            yield node
            pending.extend(reversed(list(node.values())))
        elif isinstance(node, list):
            pending.extend(reversed(node))


def thumbnail(images):
    for image in reversed(images):
        url = image.get("url", "") if isinstance(image, dict) else ""
        try:
            parsed = urlsplit(url)
            if (parsed.scheme == "https" and parsed.netloc == parsed.hostname
                    and parsed.hostname in ("i.ytimg.com", "i9.ytimg.com", "img.youtube.com")):
                return parsed._replace(query="", fragment="").geturl()
        except ValueError:
            continue
    return ""


def renderer_item(node):
    if "videoRenderer" in node or "gridVideoRenderer" in node:
        video = node.get("videoRenderer") or node["gridVideoRenderer"]
        length = text(video.get("lengthText"))
        image = video.get("thumbnail", {}).get("thumbnails", [])
        return (video.get("videoId"), text(video.get("title")),
                text(video.get("ownerText") or video.get("shortBylineText") or video.get("longBylineText")),
                thumbnail(image), length)
    video = node.get("lockupViewModel")
    if not isinstance(video, dict) or video.get("contentType") != "LOCKUP_CONTENT_TYPE_VIDEO":
        return None
    metadata = video.get("metadata", {}).get("lockupMetadataViewModel", {})
    rows = metadata.get("metadata", {}).get("contentMetadataViewModel", {}).get("metadataRows", [])
    channel = ""
    for row in rows:
        parts = row.get("metadataParts", [])
        if parts and text(parts[0].get("text")):
            channel = text(parts[0].get("text"))
            break
    content = video.get("contentImage", {})
    image = content.get("thumbnailViewModel", {}).get("image", {}).get("sources", [])
    length = next((match for node in nodes(content)
                   if DURATION.fullmatch(match := text(node))), "")
    return video.get("contentId"), text(metadata.get("title")), channel, thumbnail(image), length


def parse_home(payload):
    if not isinstance(payload, dict):
        raise FeedError("extraction")
    try:
        logged_out = payload.get("responseContext", {}).get("mainAppWebResponseContext", {}).get("loggedOut")
        if logged_out is True:
            raise FeedError("rejected")
        if logged_out is not False:
            raise FeedError("unverified")
        items = {}
        for node in nodes(payload.get("contents", {})):
            item = renderer_item(node)
            if item:
                video_id, title, channel, image, length = item
                if isinstance(video_id, str) and VIDEO_ID.fullmatch(video_id) and title.strip():
                    items.setdefault(video_id, {"id": video_id, "title": title, "channel": channel,
                                                "thumbnail": image,
                                                "duration": length if DURATION.fullmatch(length) else ""})
            if len(items) == 14:
                break
    except (TypeError, AttributeError, KeyError):
        raise FeedError("extraction") from None
    if not items:
        raise FeedError("empty")
    return list(items.values())


def fetch(raw, now):
    cookies, _ = parse_cookies(raw, now)
    version, key = web_client()
    authorization = []
    for scheme, sid in zip(("SAPISIDHASH", "SAPISID1PHASH", "SAPISID3PHASH"),
                           (cookies.get("SAPISID") or cookies.get("__Secure-3PAPISID"),
                            cookies.get("__Secure-1PAPISID"), cookies.get("__Secure-3PAPISID"))):
        if sid:
            digest = hashlib.sha1(f"{now} {sid} {ORIGIN}".encode()).hexdigest()
            authorization.append(f"{scheme} {now}_{digest}")
    headers = {"User-Agent": UA, "Content-Type": "application/json", "Origin": ORIGIN,
               "Referer": ORIGIN + "/", "X-Origin": ORIGIN,
               "X-YouTube-Client-Name": "1", "X-YouTube-Client-Version": version,
               "Authorization": " ".join(authorization),
               "Cookie": "; ".join(f"{name}={value}" for name, value in cookies.items())}
    body = json.dumps({"browseId": "FEwhat_to_watch", "context": {
        "client": {"clientName": "WEB", "clientVersion": version, "hl": "en", "gl": "US", "userAgent": UA},
        "request": {"useSsl": True}}}).encode()
    try:
        query = {"prettyPrint": "false"}
        if key:
            query["key"] = key
        return parse_home(json.loads(request("POST", "/youtubei/v1/browse?" + urlencode(query), headers, body)))
    except (ValueError, RecursionError):
        raise FeedError("extraction") from None


def refresh(raw, state_name, now):
    credential = hashlib.sha256(raw).hexdigest()
    state = read_state(state_name)
    if state.get("credential") != credential:
        state = {}
    try:
        if now < state.get("next", 0):
            if state["code"] == "authenticated":
                parse_cookies(raw, now)
            return state
        state = {"code": "authenticated", "items": fetch(raw, now), "next": now + REFRESH}
    except FeedError as error:
        failures = state.get("failures", 0) + 1
        state = {"code": str(error), "failures": failures,
                 "next": now + min(6 * REFRESH, 900 * 2 ** min(failures - 1, 5))}
    state["credential"] = credential
    write_state(state_name, state)
    return state


def choose_credentials(action):
    try:
        from PyQt6.QtCore import QEvent, Qt
        from PyQt6.QtGui import QKeyEvent
        from PyQt6.QtWidgets import QApplication, QDialog, QDialogButtonBox, QFileDialog, QLabel, QVBoxLayout
    except ImportError:
        raise FeedError("missing_gui") from None
    class CredentialApp(QApplication):
        def notify(self, receiver, event):
            if event.type() in (QEvent.Type.KeyPress, QEvent.Type.KeyRelease):
                mapping = {Qt.Key.Key_Select: Qt.Key.Key_Return, Qt.Key.Key_Back: Qt.Key.Key_Escape}
                if event.key() in mapping:
                    event = QKeyEvent(event.type(), mapping[event.key()], event.modifiers())
            return super().notify(receiver, event)

    app = CredentialApp([sys.argv[0]])
    if action == "paste":
        dialog = QDialog()
        dialog.setWindowTitle("Paste YouTube cookies")
        layout = QVBoxLayout(dialog)
        layout.addWidget(QLabel("Use the Netscape-format cookies.txt currently on the clipboard?"))
        buttons = QDialogButtonBox(QDialogButtonBox.StandardButton.Ok | QDialogButtonBox.StandardButton.Cancel)
        layout.addWidget(buttons)
        value = None

        def paste():
            nonlocal value
            clipboard = app.clipboard()
            value = clipboard.text().encode()
            clipboard.clear()
            dialog.accept()

        buttons.accepted.connect(paste)
        buttons.rejected.connect(dialog.reject)
        buttons.button(QDialogButtonBox.StandardButton.Ok).setFocus()
        dialog.exec()
        return value
    filename, _ = QFileDialog.getOpenFileName(
        None, "Import YouTube cookies.txt", "", "Text files (*.txt);;All files (*)",
        options=QFileDialog.Option.DontUseNativeDialog)
    if not filename:
        return None
    with os.fdopen(os.open(filename, os.O_RDONLY | os.O_NONBLOCK), "rb") as stream:
        if not stat.S_ISREG(os.fstat(stream.fileno()).st_mode):
            raise FeedError("invalid_cookies")
        return stream.read(MAX_COOKIES + 1)


def operation(action):
    now = int(time.time())
    incoming = choose_credentials(action) if action in ("paste", "import") else None
    with locked():
        saved = read("cookies.txt", MAX_COOKIES)
        draft = read("draft.txt", MAX_COOKIES)
        enabled = bool(saved and read("enabled", 8))
        code = None
        changed = False
        if action in ("paste", "import"):
            if incoming is None:
                code = "cancelled"
            else:
                _, incoming = parse_cookies(incoming, now)
                write("draft.txt", incoming)
                (ROOT / "draft.json").unlink(missing_ok=True)
                draft, code = incoming, "staged"
        elif action == "save" and draft:
            parse_cookies(draft, now)
            write("cookies.txt", draft)
            (ROOT / "draft.txt").unlink()
            (ROOT / "state.json").unlink(missing_ok=True)
            if (ROOT / "draft.json").exists():
                os.replace(ROOT / "draft.json", ROOT / "state.json")
            write("enabled", b"1")
            saved, draft, enabled, changed, code = draft, b"", True, True, "saved"
        elif action == "test":
            code = "no_cookies"
            if draft or saved:
                code = refresh(draft or saved, "draft.json" if draft else "state.json", now)["code"]
        elif action == "feed":
            if not enabled:
                return {}
            result = refresh(saved, "state.json", now)
            return {"items": result.get("items", [])}
        elif action == "toggle" and saved:
            if enabled:
                (ROOT / "enabled").unlink(missing_ok=True)
            else:
                write("enabled", b"1")
            enabled, changed, code = not enabled, True, "enabled" if not enabled else "disabled"
        elif action in ("clear", "discard"):
            files = ["draft.txt", "draft.json"]
            if action == "clear":
                files += ["cookies.txt", "state.json", "enabled"]
                saved, enabled, changed, code = b"", False, True, "cleared"
            for name in files:
                (ROOT / name).unlink(missing_ok=True)
            draft = b""
        state = read_state("draft.json" if draft else "state.json")
        return {"code": code or state.get("code", "ready" if saved else "no_cookies"),
                "enabled": enabled, "saved": bool(saved), "draft": bool(draft), "changed": changed}


if __name__ == "__main__":
    try:
        result = operation(sys.argv[1])
    except FeedError as error:
        result = {"code": str(error)}
    except (OSError, ValueError, IndexError):
        result = {"code": "storage"}
    print(json.dumps(result))
