# SPDX-FileCopyrightText: 2026 fedoratv contributors
# SPDX-License-Identifier: MIT
from contextlib import ExitStack
import importlib.util
import io
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread
import unittest
from unittest.mock import Mock, patch
from urllib.error import HTTPError
from urllib.parse import parse_qs, urlsplit
from urllib.request import Request, urlopen

spec = importlib.util.spec_from_file_location("music", Path(__file__).parents[1] / "scripts/fedoratv-music.py")
music = importlib.util.module_from_spec(spec)
spec.loader.exec_module(music)


class MusicTest(unittest.TestCase):
    def test_auth_uses_subsonic_token_and_never_sends_the_password(self):
        params = music.auth_params("joe", "sesame", "c19b2d")
        self.assertEqual(params["t"], "26719a1196d2a940705a59634eb18eab")
        self.assertNotIn("p", params)

    def test_server_urls(self):
        for url in ("http://192.168.1.100:3000", "http://10.0.0.1", "http://172.16.0.1",
                    "http://172.31.255.254", "http://127.0.0.2", "http://[::1]",
                    "http://localhost", "https://music.example.org", "https://8.8.8.8"):
            with self.subTest(url=url):
                self.assertEqual(music.Client(url, "joe", "sesame").base, url + "/rest/")
        for url in ("http://music.example.org", "http://music.local", "http://8.8.8.8",
                    "http://172.15.255.255", "http://172.32.0.0", "http://169.254.1.1",
                    "http://100.64.0.1", "http://[fd00::1]", "http://127.1", "http://2130706433",
                    "https://user:p@example.org", "http://joe@127.0.0.1",
                    "https://example.org?secret=x", "http://localhost?", "http://localhost#",
                    "https://example.org/#fragment", "https://", "https://example.org:bad",
                    "http://localhost:65536", "http://localhost:", "http://[::1]extra",
                    "http://local\nhost", "ftp://localhost"):
            with self.subTest(url=url), self.assertRaises(music.MusicError):
                music.Client(url, "joe", "sesame")

    def test_bridge_uses_configured_http_server_for_library_artwork_and_stream(self):
        requests = []

        class SubsonicHandler(BaseHTTPRequestHandler):
            def do_GET(self):
                url = urlsplit(self.path)
                requests.append((url.path, parse_qs(url.query), self.headers.get("Range")))
                if url.path.endswith("/getCoverArt.view"):
                    body, mime, status = b"cover", "image/png", 200
                elif url.path.endswith("/stream.view"):
                    body, mime, status = b"audio", "audio/mpeg", 206
                else:
                    body, mime, status = b'{"subsonic-response":{"status":"ok"}}', "application/json", 200
                self.send_response(status)
                self.send_header("Content-Type", mime)
                self.send_header("Content-Length", str(len(body)))
                if status == 206:
                    self.send_header("Content-Range", "bytes 0-4/10")
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *_):
                pass

        with (ThreadingHTTPServer(("127.0.0.1", 0), SubsonicHandler) as origin,
              patch.object(music, "MediaControls", side_effect=ImportError),
              patch.object(music, "secret_operation", return_value=True) as secret,
              music.Bridge() as bridge, ExitStack() as servers):
            for server in (origin, bridge):
                thread = Thread(target=server.serve_forever, daemon=True)
                thread.start()
                servers.callback(thread.join, 5)
                servers.callback(server.shutdown)
            origin_url = f"http://127.0.0.1:{origin.server_port}/subsonic"
            bridge_url = f"http://127.0.0.1:{bridge.server_port}/{bridge.capability}"
            credentials = {"url": origin_url, "username": "joe", "password": "sesame"}

            def control(action, **fields):
                request = Request(bridge_url + "/control",
                                  json.dumps(dict(action=action, **fields)).encode(),
                                  {"Content-Type": "application/json"})
                with urlopen(request, timeout=5) as response:
                    return json.load(response)

            control("test", **credentials)
            self.assertIsNone(bridge.client)
            self.assertTrue(control("save", **credentials)["persistent"])
            secret.assert_called_once_with("save", credentials)
            bridge.client = None
            secret.return_value = credentials
            generation = control("restore")["generation"]
            library = {
                "getAlbumList2": {"type": "newest"}, "getArtists": {}, "getArtist": {"id": "artist"},
                "getAlbum": {"id": "album"}, "getStarred2": {}, "getPlaylists": {},
                "getPlaylist": {"id": "playlist"}, "search3": {"query": "song"},
            }
            for action, parameters in library.items():
                self.assertEqual(control(action, parameters=parameters)["status"], "ok")
            control("scrobble", parameters={"id": "song", "submission": "true"})
            control("getAlbumList2", parameters=library["getAlbumList2"])

            with urlopen(f"{bridge_url}/{generation}/art?id=album", timeout=5) as response:
                self.assertEqual(response.read(), b"cover")
            stream = Request(f"{bridge_url}/{generation}/stream?id=song", headers={"Range": "bytes=0-4"})
            with urlopen(stream, timeout=5) as response:
                self.assertEqual(response.status, 206)
                self.assertEqual(response.headers["Content-Range"], "bytes 0-4/10")
                self.assertEqual(response.read(), b"audio")

        methods = ["ping"] * 3 + list(library) + ["scrobble", "getAlbumList2", "getCoverArt", "stream"]
        self.assertEqual([path for path, _, _ in requests],
                         [f"/subsonic/rest/{method}.view" for method in methods])
        self.assertEqual(requests[-1][2], "bytes=0-4")
        for _, query, _ in requests:
            self.assertEqual(query["u"], ["joe"])
            self.assertEqual(query["t"], [music.auth_params("joe", "sesame", query["s"][0])["t"]])
            self.assertNotIn("p", query)

    def test_api_path_pagination_and_private_cache(self):
        client = music.Client("https://music.example.org/subsonic/", "joe", "sesame")
        client.opener = Mock()
        payload = {"status": "ok", "albumList2": {"album": [{"id": "album"}]}}
        client.opener.open.side_effect = lambda *args, **kwargs: io.BytesIO(
            json.dumps({"subsonic-response": payload}).encode())
        params = {"type": "newest", "size": 20, "offset": 20}
        self.assertEqual(client.api("getAlbumList2", params), payload)
        self.assertEqual(client.api("getAlbumList2", params), payload)
        self.assertEqual(client.opener.open.call_count, 1)
        request = client.opener.open.call_args[0][0]
        url = urlsplit(request.full_url)
        self.assertEqual(url.path, "/subsonic/rest/getAlbumList2.view")
        self.assertEqual(parse_qs(url.query)["offset"], ["20"])
        self.assertNotIn("sesame", request.full_url)
        client.api("getAlbumList2", dict(params, offset=40))
        self.assertEqual(client.opener.open.call_count, 2)

    def test_auth_failure_redacts_server_error(self):
        client = music.Client("https://music.example.org", "joe", "sesame")
        client.opener = Mock()
        client.opener.open.side_effect = HTTPError("https://music.example.org/?token=private", 401,
                                                   "private diagnostic", {}, io.BytesIO())
        with self.assertRaisesRegex(music.MusicError, "^The server refused authentication[.]$"):
            client.api("ping", {})
        client.opener.open.side_effect = None
        client.opener.open.return_value = io.BytesIO(
            b'{"subsonic-response":{"status":"failed","error":{"code":41,"message":"private"}}}')
        with self.assertRaisesRegex(music.MusicError, "^Authentication failed"):
            client.api("ping", {})

    def test_secret_service_unavailable_falls_back(self):
        with patch.object(music, "UnlockedSecrets", side_effect=ImportError):
            self.assertIsNone(music.secret_operation("save", {"password": "session-only"}))
        self.assertIsNone(music.NoRedirects().redirect_request(None, None, 302, "", {}, "https://other"))
