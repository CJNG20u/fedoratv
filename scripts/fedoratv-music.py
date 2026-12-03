#!/usr/bin/python3 -I
# SPDX-FileCopyrightText: 2026 fedoratv contributors
# SPDX-License-Identifier: MIT
"""Private session bridge between the homescreen, Subsonic and Qt Multimedia."""

import hashlib
import hmac
import ipaddress
import json
import re
import secrets
import subprocess
import sys
import time
from collections import deque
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
            if action in ("test", "save"):
                client = Client(request["url"], request["username"], request["password"])
                client.api("ping", {})
                if action == "save":
                    self.server.client = client
                    self.server.generation = secrets.token_hex(8)
                payload = {"generation": self.server.generation, "mpris": bool(self.server.controls)}
                if action == "save":
                    credentials = {key: request[key] for key in ("url", "username", "password")}
                    payload["persistent"] = bool(secret_operation("save", credentials))
            elif action == "restore":
                credentials = secret_operation("load")
                payload = {}
                if credentials:
                    client = Client(**credentials)
                    client.api("ping", {})
                    self.server.client = client
                    self.server.generation = secrets.token_hex(8)
                    payload = {"generation": self.server.generation, "persistent": True,
                               "mpris": bool(self.server.controls)}
            elif action == "disconnect":
                self.server.client = None
                self.server.generation = secrets.token_hex(8)
                if self.server.controls:
                    self.server.controls.exchange({})
                payload = {"cleared": secret_operation("clear") is not False}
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
