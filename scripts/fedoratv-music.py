#!/usr/bin/python3 -I
# SPDX-FileCopyrightText: 2026 fedoratv contributors
# SPDX-License-Identifier: MIT
"""Private session bridge between the homescreen, Subsonic and Qt Multimedia."""

import hashlib
import hmac
import ipaddress
import json
import os
import re
import secrets
import subprocess
import stat
import sys
import time
import unicodedata
from collections import OrderedDict, deque
from contextlib import contextmanager
from email.utils import parsedate_to_datetime
from pathlib import Path
from threading import Lock, Thread
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.error import HTTPError, URLError
from urllib.parse import parse_qs, urlencode, urlsplit
from urllib.request import HTTPRedirectHandler, ProxyHandler, Request, build_opener


class MusicError(Exception):
    def __init__(self, message, code=None):
        super().__init__(message)
        self.code = code


class NoRedirects(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


LRC_TIMESTAMP = re.compile(r"\[(\d{1,3}):([0-5]\d)(?:[.:](\d{1,3}))?\]")


def parse_lrc(text):
    offset = re.search(r"^\s*\[offset:\s*([+-]?\d{1,9})\s*\]", text, re.I | re.M)
    offset = int(offset[1]) if offset else 0
    lines = []
    for raw in text.splitlines():
        raw = raw.lstrip("\ufeff \t")
        position = 0
        starts = []
        while match := LRC_TIMESTAMP.match(raw, position):
            fraction = (match[3] or "").ljust(3, "0")
            starts.append(int(match[1]) * 60000 + int(match[2]) * 1000 + int(fraction) - offset)
            position = match.end()
        lines.extend({"start": start, "text": raw[position:].strip()} for start in starts)
    return sorted(lines, key=lambda line: line["start"]) if any(line["text"] for line in lines) else []


def normalize_lyrics_tag(value):
    if not isinstance(value, str):
        return ""
    folded = unicodedata.normalize("NFKC", value).casefold()
    return " ".join("".join(ch if ch.isalnum() else " " for ch in folded).split())


def clean_lyrics_tags(title, artist, album):
    # Remove upload labels while retaining recording and edition names.
    artist = re.sub(r"\s*[-–—]\s*topic$", "", artist, flags=re.I).strip()
    title = re.sub(r"\s*[\[(](?:official\s+(?:music\s+)?video|official audio|lyrics? video)[\])]\s*$",
                   "", title, flags=re.I).strip()
    title = re.sub(rf"^{re.escape(artist)}\s*[-–—:]\s+", "", title, count=1, flags=re.I) if artist else title
    if normalize_lyrics_tag(album) in {"unknown", "unknown album", "singles", "youtube stream", "youtube music"}:
        album = ""
    return title, artist, album


def lrclib_match(record, title, artist, album, duration):
    if not isinstance(record, dict):
        return None
    title_key, artist_key, album_key = map(normalize_lyrics_tag, clean_lyrics_tags(title, artist, album))
    tags = (record.get("trackName") or record.get("name"), record.get("artistName"), record.get("albumName"))
    candidate_title, candidate_artist, candidate_album = map(
        normalize_lyrics_tag, clean_lyrics_tags(*(value if isinstance(value, str) else "" for value in tags)))
    seconds = record.get("duration")
    if (candidate_title != title_key or candidate_artist != artist_key
            or (album_key and candidate_album != album_key)
            or (duration and (type(seconds) not in (int, float)
                              or not duration - 2 <= seconds <= duration + 2))):
        return None
    if record.get("instrumental") is True:
        return {"synced": False, "lines": []}
    synced = record.get("syncedLyrics")
    lines = parse_lrc(synced) if isinstance(synced, str) else []
    if lines:
        return {"synced": True, "lines": lines}
    plain = record.get("plainLyrics")
    if isinstance(plain, str) and plain.strip():
        return {"synced": False, "lines": [{"text": line} for line in plain.strip().splitlines()]}
    return None


class LRCLib:
    def __init__(self):
        self.opener = build_opener(ProxyHandler({}), NoRedirects())
        self.lock = Lock()
        self.cache = OrderedDict()
        self.next_request = 0
        self.retry_until = 0

    def lookup(self, title, artist, album, duration):
        tags = (title, artist, album)
        if any(not isinstance(tag, str) or len(tag) > 512 for tag in tags):
            raise MusicError("Invalid track metadata.")
        # URL-like and IP-like tags sometimes come from channel names or file names.
        if any(re.search(r"://|\b(?:\d{1,3}\.){3}\d{1,3}\b|(?i::[0-9a-f]*:[0-9a-f]*)", tag)
               for tag in tags):
            return None
        title, artist, album = clean_lyrics_tags(*(tag.strip() for tag in tags))
        if type(duration) not in (int, float):
            raise MusicError("Invalid track duration.")
        duration = round(duration) if 1 <= duration <= 3600 else 0
        keys = tuple(map(normalize_lyrics_tag, (title, artist, album)))
        if (not keys[0] or keys[1] in {"", "unknown", "unknown artist", "various artists"}
                or not (keys[2] or duration)):
            return None

        key = (*keys, duration)
        with self.lock:
            cached = self.cache.get(key)
            if cached and time.monotonic() < cached[0]:
                self.cache.move_to_end(key)
                return cached[1]
            result = self.fetch(title, artist, album, duration)
            self.cache[key] = (time.monotonic() + (21600 if result else 900), result)
            self.cache.move_to_end(key)
            if len(self.cache) > 128:
                self.cache.popitem(last=False)
            return result

    def fetch(self, title, artist, album, duration):
        query = {"track_name": title, "artist_name": artist}
        if album:
            query["album_name"] = album
        signature = dict(query, duration=duration) if duration else query
        target = (title, artist, album, duration)
        exact = lrclib_match(self.request("get", signature), *target)
        if exact and (exact["synced"] or not exact["lines"]):
            return exact if exact["lines"] else None
        best = exact
        try:
            results = self.request("search", query)
            if results is None:  # HTTP 404
                results = []
            if not isinstance(results, list):
                raise MusicError("LRCLIB returned an invalid response.")
        except MusicError:
            if exact:
                return exact
            raise
        for record in results:
            candidate = lrclib_match(record, *target)
            if candidate and candidate["synced"]:
                return candidate
            if candidate and candidate["lines"] and best is None:
                best = candidate
        return best

    def request(self, endpoint, query):
        now = time.monotonic()
        if now < self.retry_until:
            raise MusicError("LRCLIB is temporarily busy. Try lyrics again later.")
        time.sleep(max(0, self.next_request - now))
        request = Request(f"https://lrclib.net/api/{endpoint}?" + urlencode(query), headers={
            "Accept": "application/json",
            "User-Agent": "FedoraTV/1.0 (https://github.com/CJNG20u/fedoratv)",
        })
        try:
            with self.opener.open(request, timeout=5) as response:
                data = response.read(2 * 1024 * 1024 + 1)
                if len(data) > 2 * 1024 * 1024:
                    raise MusicError("LRCLIB returned an oversized response.")
                return json.loads(data)
        except HTTPError as err:
            with err:
                if err.code == 404:
                    return None
                if err.code in (429, 503):
                    self.defer_retry(err.headers.get("Retry-After"), 60 if err.code == 429 else 5)
                    raise MusicError("LRCLIB is temporarily busy. Try lyrics again later.") from None
                raise MusicError("LRCLIB could not complete the request.") from None
        except (URLError, OSError, ValueError):
            raise MusicError("LRCLIB could not be reached or returned an invalid response.") from None
        finally:
            self.next_request = time.monotonic() + 0.35

    def defer_retry(self, header, default):
        delay = default
        if header:
            try:
                delay = int(header)
            except ValueError:
                try:
                    delay = parsedate_to_datetime(header).timestamp() - time.time()
                except (ValueError, TypeError, OverflowError):
                    pass
        delay = max(1, delay)
        self.retry_until = time.monotonic() + delay + secrets.randbelow(1000) / 1000


def auth_params(user, password, salt):
    token = hashlib.md5((password + salt).encode(), usedforsecurity=False).hexdigest()
    return {"u": user, "t": token, "s": salt, "v": "1.16.1", "c": "FedoraTV", "f": "json"}


ENDPOINTS = {
    "ping": set(), "getAlbumList2": {"type", "size", "offset"}, "getArtists": set(),
    "getStarred2": set(), "getPlaylists": set(), "getMusicFolders": set(), "search3": {
        "query", "albumCount", "artistCount", "songCount", "albumOffset", "artistOffset", "songOffset"
    },
    "getAlbum": {"id"}, "getArtist": {"id"}, "getPlaylist": {"id"},
    "scrobble": {"id", "submission"}, "getCoverArt": {"id", "size"}, "stream": {"id"},
    "getLyricsBySongId": {"id"}, "getLyrics": {"artist", "title"},
}

PRIVATE_IPV4_NETWORKS = tuple(map(ipaddress.IPv4Network, (
    "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16",
)))


def allows_http(host):
    if host == "localhost":
        return True
    try:
        address = ipaddress.ip_address(host)
    except ValueError:
        return False
    if isinstance(address, ipaddress.IPv4Address):
        return address.is_loopback or any(address in network for network in PRIVATE_IPV4_NETWORKS)
    return address == ipaddress.IPv6Address("::1")


class Client:
    def __init__(self, url, username, password):
        try:
            url = url.strip()
            if (any(ch.isspace() or ord(ch) < 32 or ord(ch) == 127 for ch in url)
                    or any(ch in url for ch in "?#\\")):
                raise ValueError
            parts = urlsplit(url)
            if (parts.scheme not in ("http", "https") or not parts.hostname
                    or parts.username is not None or parts.netloc.endswith(":")
                    or not re.fullmatch(r"(?:\[[^\]]+\]|[^\[\]:]+)(?::[0-9]+)?", parts.netloc)
                    or parts.port == 0):
                raise ValueError
        except ValueError:
            raise MusicError("Enter a valid HTTP or HTTPS server URL without credentials, a query or a fragment.") from None
        if parts.scheme == "http" and not allows_http(parts.hostname):
            raise MusicError("Use HTTPS unless the server address is private IPv4 or loopback.")
        if not username or not password:
            raise MusicError("Enter a username and password.")
        self.base = parts.geturl().rstrip("/") + "/rest/"
        self.username = username
        self.password = password
        self.cache = {}
        self.opener = build_opener(ProxyHandler({}), NoRedirects())

    def open(self, method, parameters, headers=None):
        if method not in ENDPOINTS or set(parameters) - ENDPOINTS[method]:
            raise MusicError("Unsupported music request.")
        query = auth_params(self.username, self.password, secrets.token_hex(16))
        query.update(parameters)
        request = Request(self.base + method + ".view?" + urlencode(query), headers=headers or {})
        try:
            return self.opener.open(request, timeout=12)
        except HTTPError as err:
            err.close()
            if err.code in (401, 403):
                raise MusicError("The server refused authentication.") from None
            if method == "stream" and err.code == 404:
                raise MusicError("The server could not find or access the audio file.") from None
            raise MusicError(f"The music server returned HTTP {err.code}.") from None
        except (URLError, TimeoutError, OSError, ValueError):
            message = "Could not reach the music server. Check the connection."
            if request.type == "https":
                message = "Could not reach the music server. Check the connection and TLS certificate."
            raise MusicError(message) from None

    def api(self, method, parameters):
        key = (method, tuple(sorted(parameters.items())))
        cached = self.cache.get(key)
        if cached and time.monotonic() - cached[0] < 45:
            return cached[1]
        try:
            with self.open(method, parameters) as response:
                payload = json.loads(response.read(8 * 1024 * 1024))["subsonic-response"]
            if payload["status"] != "ok":
                code = payload.get("error", {}).get("code")
                if code in (40, 41, 50):
                    raise MusicError("Authentication failed or the server does not allow token access.")
                if code == 70:
                    raise MusicError("This item is no longer available.")
                raise MusicError("The music server could not complete the request.", code)
        except (ValueError, KeyError, TypeError, AttributeError, OSError):
            raise MusicError("The music server returned an incomplete response.") from None
        if method not in ("ping", "scrobble"):
            if len(self.cache) >= 32:
                self.cache.pop(next(iter(self.cache)), None)
            self.cache[key] = (time.monotonic(), payload)
        if method == "scrobble":
            self.cache.clear()
        return payload

    def browse_songs(self, offset, by_album):
        if not isinstance(offset, int) or offset < 0 or not isinstance(by_album, bool):
            raise MusicError("Invalid song page.")
        if not by_album:
            size = 20
            try:
                payload = self.api("search3", {"query": '""', "songCount": size, "songOffset": offset,
                                               "albumCount": 0, "artistCount": 0})
                songs = entries(payload.get("searchResult3"), "song")
            except MusicError as err:
                if offset or err.code not in (0, 10):
                    raise
                songs = []
            if songs or offset:
                return {"songs": songs, "nextOffset": offset + size if len(songs) >= size else None,
                        "byAlbum": False}

        # Some servers only return tracks for a nonempty search. Page through
        # album details in small batches so the first screen can load promptly.
        size = 5
        payload = self.api("getAlbumList2", {"type": "alphabeticalByName", "size": size, "offset": offset})
        albums = entries(payload.get("albumList2"), "album")
        songs = []
        for album in albums:
            if album.get("id") not in (None, ""):
                detail = self.api("getAlbum", {"id": album["id"]})
                songs.extend(entries(detail.get("album"), "song"))
        return {"songs": songs, "nextOffset": offset + size if len(albums) >= size else None,
                "byAlbum": True}

    def open_media(self, artwork, parameters, headers):
        origin = self.open("getCoverArt" if artwork else "stream", parameters, headers)
        mime = origin.headers.get_content_type()
        if (artwork and not mime.startswith("image/")) or mime in (
                "text/xml", "application/xml", "application/json", "text/html"):
            with origin:
                if not artwork and mime == "application/json":
                    try:
                        code = json.loads(origin.read(16384))["subsonic-response"]["error"]["code"]
                    except (ValueError, TypeError, KeyError, OSError):
                        code = None
                    if code in (40, 41, 50):
                        raise MusicError("The server refused authentication or streaming access.")
                    if code == 70:
                        raise MusicError("The server could not find or access the audio file.")
            raise MusicError("The server did not return an audio stream." if not artwork
                             else "The server did not return artwork.")
        return origin


def entries(payload, key):
    values = payload.get(key) if isinstance(payload, dict) else None
    if isinstance(values, dict):
        return [values]
    return [item for item in values if isinstance(item, dict)] if isinstance(values, list) else []


class UnlockedSecrets:
    """Use an already unlocked Secret Service collection without calling Unlock or Prompt."""

    service = "org.freedesktop.secrets"
    root = "/org/freedesktop/secrets"
    attributes = {"application": "fedoratv", "integration": "subsonic"}

    def __init__(self):
        from gi.repository import Gio, GLib

        self.gio, self.variant = Gio, GLib.Variant
        self.bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)

    def call(self, path, interface, method, signature=None, values=None):
        return self.bus.call_sync(
            self.service, path, interface, method, self.variant(signature, values) if signature else None,
            None, self.gio.DBusCallFlags.NO_AUTO_START, 1500, None,
        ).unpack()

    def item_paths(self):
        return self.call(self.root, self.service + ".Service", "SearchItems", "(a{ss})", (self.attributes,))

    def session(self):
        return self.call(self.root, self.service + ".Service", "OpenSession", "(sv)",
                         ("plain", self.variant("s", "")))[1]

    def close_session(self, session):
        self.call(session, self.service + ".Session", "Close")

    def load(self):
        unlocked, _ = self.item_paths()
        if not unlocked:
            return None
        session = self.session()
        try:
            secret, = self.call(unlocked[0], self.service + ".Item", "GetSecret", "(o)", (session,))
            return json.loads(bytes(secret[2]))
        finally:
            self.close_session(session)

    def save(self, value):
        collection, = self.call(self.root, self.service + ".Service", "ReadAlias", "(s)", ("default",))
        if collection == "/":
            return False
        locked, = self.call(collection, "org.freedesktop.DBus.Properties", "Get", "(ss)",
                            (self.service + ".Collection", "Locked"))
        if locked:
            return False
        session = self.session()
        try:
            properties = {
                self.service + ".Item.Label": self.variant("s", "Fedora TV Music"),
                self.service + ".Item.Attributes": self.variant("a{ss}", self.attributes),
            }
            secret = (session, [], json.dumps(value).encode(), "application/json")
            item, prompt = self.call(collection, self.service + ".Collection", "CreateItem",
                                     "(a{sv}(oayays)b)", (properties, secret, True))
            return prompt == "/" and item != "/"
        finally:
            self.close_session(session)

    def clear(self):
        unlocked, locked = self.item_paths()
        success = not locked
        for item in unlocked:
            prompt, = self.call(item, self.service + ".Item", "Delete")
            success = success and prompt == "/"
        return success


def secret_operation(method, *args):
    try:
        return getattr(UnlockedSecrets(), method)(*args)
    except Exception:
        # Secret Service may be absent, locked, or unavailable during session startup.
        return None


class MusicConfig:
    """Current connection metadata and owner-only fallback outside the installed code."""

    keys = ("url", "username", "password")
    filename = "music.json"

    def __init__(self):
        config = Path(os.environ.get("XDG_CONFIG_HOME", ""))
        self.directory = (config if config.is_absolute() else Path.home() / ".config") / "fedoratv"

    @contextmanager
    def directory_fd(self, create=False):
        if create:
            self.directory.mkdir(mode=0o700, parents=True, exist_ok=True)
        fd = os.open(self.directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            if os.fstat(fd).st_uid != os.geteuid():
                raise PermissionError
            os.fchmod(fd, 0o700)
            yield fd
        finally:
            os.close(fd)

    def read(self):
        try:
            with self.directory_fd() as directory:
                fd = os.open(self.filename, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
                with os.fdopen(fd, "rb") as stream:
                    info = os.fstat(stream.fileno())
                    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or info.st_nlink != 1:
                        raise PermissionError
                    os.fchmod(stream.fileno(), 0o600)
                    record = json.loads(stream.read(32768))
            if not isinstance(record, dict) or record.get("storage") not in ("file", "keyring", "forgotten"):
                raise ValueError
            return record
        except FileNotFoundError:
            return None
        except (OSError, ValueError):
            raise MusicError("The saved Music server configuration could not be read securely.") from None

    @contextmanager
    def prepare(self, record):
        try:
            encoded = json.dumps(record, ensure_ascii=False).encode()
            with self.directory_fd(create=True) as directory:
                name = ".music-" + secrets.token_hex(12)
                fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600, dir_fd=directory)
                try:
                    with os.fdopen(fd, "wb") as stream:
                        os.fchmod(stream.fileno(), 0o600)
                        stream.write(encoded)
                        stream.flush()
                        os.fsync(stream.fileno())
                    yield lambda: os.replace(name, self.filename, src_dir_fd=directory, dst_dir_fd=directory)
                finally:
                    try:
                        os.unlink(name, dir_fd=directory)
                    except FileNotFoundError:
                        pass
        except (OSError, ValueError):
            raise MusicError("The Music server configuration could not be saved securely.") from None

    def write(self, record):
        with self.prepare(record) as publish:
            publish()

    @classmethod
    def credentials(cls, record):
        if isinstance(record, dict) and all(isinstance(record.get(key), str) and record[key] for key in cls.keys):
            return {key: record[key] for key in cls.keys}
        return None

    @staticmethod
    def public(record):
        return {key: record[key] for key in ("url", "username") if isinstance(record.get(key), str)}

    def save(self, credentials):
        self.read()
        if self.save_in_keyring(credentials):
            return "keyring"
        self.write(dict(credentials, storage="file"))
        return "file"

    def save_in_keyring(self, credentials):
        # Stage the metadata before updating the keyring. Keep the old keyring
        # record format so older builds can still read the connection.
        with self.prepare(dict(self.public(credentials), storage="keyring")) as publish:
            if secret_operation("save", credentials):
                publish()
                return True
        return False

    def load(self):
        record = self.read()
        if record is None:
            credentials = self.credentials(secret_operation("load"))
            if credentials:
                Client(**credentials)
                # Copy the metadata of a legacy record without modifying its keyring item.
                self.write(dict(self.public(credentials), storage="keyring"))
                return credentials, self.public(credentials)
            return None, {}
        if record["storage"] == "forgotten":
            if record.get("pending") and secret_operation("clear"):
                self.write({"storage": "forgotten"})
            return None, {}
        public = self.public(record)
        if record["storage"] == "file":
            credentials = self.credentials(record)
            if credentials:
                try:
                    self.save_in_keyring(credentials)
                except MusicError:
                    # The existing fallback is still usable.
                    pass
        else:
            credentials = self.credentials(secret_operation("load"))
            if credentials and self.public(credentials) != public:
                credentials = None
        return credentials, public

    def forget(self):
        # Persist the user's intent before attempting any keyring deletion.
        self.write({"storage": "forgotten", "pending": True})
        if secret_operation("clear"):
            self.write({"storage": "forgotten"})
            return True
        return False


class MediaControls:
    name = "org.mpris.MediaPlayer2"
    player = name + ".Player"
    path = "/org/mpris/MediaPlayer2"
    methods = {"Next": "", "Previous": "", "Pause": "", "PlayPause": "", "Stop": "",
               "Play": "", "Seek": "x", "SetPosition": "ox", "OpenUri": "s"}
    writable = {"LoopStatus", "Rate", "Shuffle", "Volume"}
    properties = {
        "PlaybackStatus": ("s", "Stopped"), "LoopStatus": ("s", "None"), "Rate": ("d", 1.0),
        "Shuffle": ("b", False), "Metadata": ("a{sv}", {}), "Volume": ("d", 1.0),
        "Position": ("x", 0), "MinimumRate": ("d", 1.0), "MaximumRate": ("d", 1.0),
        "CanGoNext": ("b", False), "CanGoPrevious": ("b", False), "CanPlay": ("b", False),
        "CanPause": ("b", False), "CanSeek": ("b", False), "CanControl": ("b", True),
    }
    root_properties = {
        "CanQuit": ("b", False), "CanRaise": ("b", False), "HasTrackList": ("b", False),
        "Identity": ("s", "Fedora TV Music"), "SupportedUriSchemes": ("as", []),
        "SupportedMimeTypes": ("as", []),
    }

    def __init__(self):
        from gi.repository import Gio, GLib

        self.glib, self.variant = GLib, GLib.Variant
        self.commands = deque(maxlen=32)
        self.lock = Lock()
        self.values = {key: value for key, (_, value) in self.properties.items()}
        self.bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)

        def interface(name, methods, properties, signals=""):
            xml = [f'<interface name="{name}">']
            for method, inputs in methods.items():
                args = "".join(f'<arg type="{arg}" direction="in"/>' for arg in inputs)
                xml.append(f'<method name="{method}">{args}</method>')
            for prop, (signature, _) in properties.items():
                access = "readwrite" if prop in self.writable else "read"
                xml.append(f'<property name="{prop}" type="{signature}" access="{access}"/>')
            return "".join(xml) + signals + "</interface>"

        root = interface(self.name, {"Raise": "", "Quit": ""}, self.root_properties)
        player = interface(self.player, self.methods, self.properties, '<signal name="Seeked"><arg type="x"/></signal>')
        self.info = Gio.DBusNodeInfo.new_for_xml("<node>" + root + player + "</node>")
        for definition in self.info.interfaces:
            self.bus.register_object(self.path, definition, self.invoke, self.get, self.set)
        self.owner = Gio.bus_own_name_on_connection(
            self.bus, self.name + ".FedoraTV", Gio.BusNameOwnerFlags.NONE, None, None)
        Thread(target=GLib.MainLoop().run, daemon=True).start()

    def invoke(self, _bus, _sender, _path, interface, method, args, invocation):
        if interface != self.player or method == "OpenUri":
            invocation.return_dbus_error("org.freedesktop.DBus.Error.NotSupported", "Unsupported action")
            return
        self.commands.append([method, *args.unpack()])
        invocation.return_value(self.variant("()", ()))

    def get(self, _bus, _sender, _path, interface, name):
        if interface == self.player:
            return self.variant(self.properties[name][0], self.values[name])
        return self.variant(*self.root_properties[name])

    def set(self, _bus, _sender, _path, _interface, name, value):
        if name == "Rate":
            return value.unpack() == 1.0
        self.commands.append([name, value.unpack()])
        return True

    def exchange(self, state):
        self.glib.idle_add(self.update, state)
        with self.lock:
            commands = []
            while self.commands:
                commands.append(self.commands.popleft())
            return commands

    def update(self, state):
        values = {key: state.get(key, default) for key, (_, default) in self.properties.items()}
        metadata = {}
        track = state.get("track")
        if track:
            metadata = {
                "mpris:trackid": self.variant("o", "/org/mpris/MediaPlayer2/track/" + str(int(track["serial"]))),
                "xesam:title": self.variant("s", track["title"]),
                "xesam:artist": self.variant("as", [track["artist"]]),
                "xesam:album": self.variant("s", track["album"]),
                "mpris:length": self.variant("x", int(track["length"])),
            }
        values["Metadata"] = metadata
        changed = {key: self.variant(self.properties[key][0], value) for key, value in values.items()
                   if key != "Position" and self.values[key] != value}
        self.values = values
        if changed:
            self.bus.emit_signal(None, self.path, "org.freedesktop.DBus.Properties", "PropertiesChanged",
                                 self.variant("(sa{sv}as)", (self.player, changed, [])))
        if state.get("seeked"):
            self.bus.emit_signal(None, self.path, self.player, "Seeked",
                                 self.variant("(x)", (values["Position"],)))
        return False



class Bridge(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self):
        super().__init__(("127.0.0.1", 0), Handler)
        self.capability = secrets.token_urlsafe(32)
        self.last_seen = time.monotonic()
        self.timeout = 5
        self.client = None
        self.config = MusicConfig()
        self.config_lock = Lock()
        self.lyrics = LRCLib()
        self.generation = secrets.token_hex(8)
        try:
            self.controls = MediaControls()
        except Exception:
            self.controls = None


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def setup(self):
        super().setup()
        self.connection.settimeout(15)

    def route(self):
        path = urlsplit(self.path)
        parts = path.path.split("/")
        if (len(parts) < 3 or not hmac.compare_digest(parts[1].encode(), self.server.capability.encode())
                or self.headers.get("Host") != f"127.0.0.1:{self.server.server_port}"):
            self.send_error(404)
            return None, {}
        self.server.last_seen = time.monotonic()
        return "/".join(parts[2:]), {key: val[0] for key, val in parse_qs(path.query).items()}

    def json_response(self, payload, status=200):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        route, _ = self.route()
        if route != "control":
            if route is not None:
                self.send_error(404)
            return
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 8192 or self.headers.get_content_type() != "application/json":
                raise MusicError("Invalid music request.")
            request = json.loads(self.rfile.read(size))
            action = request["action"]
            if action in ("test", "save", "restore", "disconnect"):
                with self.server.config_lock:
                    payload = self.configure(action, request)
            elif action == "media":
                payload = {"commands": self.server.controls.exchange(request["state"]) if self.server.controls else []}
            elif action == "heartbeat":
                payload = {}
            else:
                client = self.server.client
                if not client:
                    raise MusicError("Connect to a music server first.")
                parameters = request.get("parameters", {})
                if action == "browseSongs":
                    payload = client.browse_songs(parameters["offset"], parameters["byAlbum"])
                elif action == "lrclibLyrics":
                    payload = {"lyrics": self.server.lyrics.lookup(
                        parameters["title"], parameters["artist"], parameters["album"], parameters["duration"])}
                elif action == "checkStream":
                    with client.open_media(False, parameters, {"Range": "bytes=0-0"}):
                        payload = {}
                elif action in ENDPOINTS and action not in {"stream", "getCoverArt"}:
                    payload = client.api(action, parameters)
                else:
                    raise MusicError("Unsupported music request.")
            self.json_response(payload)
        except MusicError as err:
            self.json_response({"error": str(err)}, 400)
        except (ValueError, KeyError, TypeError):
            self.json_response({"error": "Invalid music request."}, 400)
        except (BrokenPipeError, ConnectionResetError, TimeoutError):
            pass

    def configure(self, action, request):
        config = self.server.config
        if action == "disconnect":
            cleared = config.forget()
            self.server.client = None
            self.server.generation = secrets.token_hex(8)
            if self.server.controls:
                self.server.controls.exchange({})
            return {"cleared": cleared}
        if action == "restore":
            credentials, public = config.load()
            if not credentials:
                return {"settings": public, "error": "The saved Music password is unavailable. Unlock Secret Service "
                        "or reenter the app password."} if public else {}
        else:
            credentials = {key: request[key] for key in config.keys}
            if not all(isinstance(value, str) for value in credentials.values()):
                raise MusicError("Invalid Music server configuration.")
            credentials["url"] = credentials["url"].strip()
            if not credentials["password"]:
                saved, _ = config.load()
                if saved and config.public(saved) == config.public(credentials):
                    credentials = saved
            public = config.public(credentials)
        try:
            client = Client(**credentials)
            client.api("ping", {})
        except MusicError as err:
            if action == "restore":
                return {"settings": public, "error": str(err)}
            raise
        if action == "test":
            return {}
        payload = {"settings": public, "persistent": True, "mpris": bool(self.server.controls)}
        if action == "save":
            payload["storage"] = config.save(credentials)
        self.server.client = client
        self.server.generation = secrets.token_hex(8)
        payload["generation"] = self.server.generation
        return payload

    def do_HEAD(self):
        self.serve_media(head_only=True)

    def do_GET(self):
        self.serve_media()

    def serve_media(self, head_only=False):
        route, parameters = self.route()
        if route is None:
            return
        # A URL from a previous connection must never resolve under a new account.
        client = self.server.client
        if route not in (f"{self.server.generation}/art", f"{self.server.generation}/stream"):
            self.send_error(404)
            return
        if not client or client is not self.server.client or not parameters.get("id"):
            self.send_error(404)
            return
        artwork = route.endswith("/art")
        headers = {}
        byte_range = self.headers.get("Range", "")
        if not artwork and re.fullmatch(r"bytes=(?:\d+-\d*|-\d+)", byte_range):
            headers["Range"] = byte_range
        try:
            origin = client.open_media(artwork, parameters, headers)
        except MusicError:
            self.send_error(502)
            return
        try:
            with origin:
                mime = origin.headers.get_content_type()
                self.send_response(origin.status)
                self.send_header("Content-Type", mime)
                self.send_header("Cache-Control", "no-store")
                for name in ("Content-Length", "Content-Range", "Accept-Ranges"):
                    if origin.headers.get(name):
                        self.send_header(name, origin.headers[name])
                self.end_headers()
                if head_only:
                    return
                while client is self.server.client:
                    chunk = origin.read(64 * 1024)
                    if not chunk:
                        break
                    self.wfile.write(chunk)
        except OSError:
            pass


def main():
    if sys.argv[1:] == ["--serve"]:
        with Bridge() as server:
            print(f"http://127.0.0.1:{server.server_port}/{server.capability}", flush=True)
            while time.monotonic() - server.last_seen < 90:
                server.handle_request()
        return
    child = subprocess.Popen(
        [sys.executable, "-I", __file__, "--serve"], stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, start_new_session=True, text=True,
    )
    with child.stdout:
        address = child.stdout.readline().strip()
    if not address:
        return 1
    print(address)
    return 0


if __name__ == "__main__":
    sys.exit(main())
