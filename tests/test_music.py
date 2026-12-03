# SPDX-FileCopyrightText: 2026 fedoratv contributors
# SPDX-License-Identifier: MIT
from contextlib import ExitStack
import importlib.util
import io
import json
import os
from email.message import Message
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread
import unittest
from unittest.mock import Mock, patch
from urllib.error import HTTPError, URLError
from urllib.parse import parse_qs, urlsplit
from urllib.request import Request, urlopen

spec = importlib.util.spec_from_file_location("music", Path(__file__).parents[1] / "scripts/fedoratv-music.py")
music = importlib.util.module_from_spec(spec)
spec.loader.exec_module(music)

XLAB_TRACK = {"id": "42", "parent": "al-WyJBcnRpc3QiLCJBbGJ1bSJd", "isDir": False,
              "title": "First Track", "album": "Album", "artist": "Artist", "track": 1,
              "coverArt": "42", "contentType": "audio/mpeg", "suffix": "mp3", "duration": 227,
              "isVideo": False, "type": "music", "mediaType": "song"}
XLAB_PLAYLIST = {"id": "pl-7", "name": "Road Trip", "coverArt": "42", "songCount": 1, "duration": 227}
XLAB_RESULTS = {
    "getMusicFolders": {"musicFolders": {"musicFolder": [{"id": 1, "name": "Music"}]}},
    "getArtists": {"artists": {"index": [{"name": "A", "artist": [{"id": "ar-QXJ0aXN0", "name": "Artist"}]}]}},
    "getAlbumList2": {"albumList2": {"album": [{"id": XLAB_TRACK["parent"], "name": "Album", "songCount": 1}]}},
    "getPlaylists": {"playlists": {"playlist": [XLAB_PLAYLIST]}},
    "getPlaylist": {"playlist": dict(XLAB_PLAYLIST, entry=[XLAB_TRACK])},
    "search3": {"searchResult3": {"artist": [], "album": [], "song": [XLAB_TRACK]}},
    "getLyricsBySongId": {"lyricsList": {"structuredLyrics": []}},
    "getLyrics": {"lyrics": {}},
}

LRCLIB_TRACK = {"trackName": "First Track", "artistName": "Artist", "albumName": "Album", "duration": 227}


class LRCLibTest(unittest.TestCase):
    def setUp(self):
        self.client = music.LRCLib()
        self.client.opener = Mock()
        sleep = patch.object(music.time, "sleep")
        sleep.start()
        self.addCleanup(sleep.stop)

    def lookup(self, title="First Track", artist="Artist", album="Album", duration=227):
        return self.client.lookup(title, artist, album, duration)

    def response(self, data):
        return io.BytesIO(json.dumps(data).encode())

    def test_exact_timed_lyrics_parse_offsets_fractions_and_repeated_timestamps(self):
        self.client.opener.open.return_value = self.response(dict(
            LRCLIB_TRACK, plainLyrics="Fallback", syncedLyrics=(
                "[ar:Artist]\n[offset:+250]\n[00:08.125]Second line\n"
                "[00:02.5][00:13.05]First line\n[00:15]\n")))
        expect = {"synced": True, "lines": [
            {"start": 2250, "text": "First line"}, {"start": 7875, "text": "Second line"},
            {"start": 12800, "text": "First line"}, {"start": 14750, "text": ""},
        ]}
        self.assertEqual(self.lookup("Artist - First Track (Official Video)", "Artist - Topic"), expect)
        self.assertEqual(self.lookup(), expect)
        self.client.opener.open.assert_called_once()
        request = self.client.opener.open.call_args.args[0]
        url = urlsplit(request.full_url)
        self.assertEqual((url.scheme, url.netloc, url.path), ("https", "lrclib.net", "/api/get"))
        self.assertEqual(parse_qs(url.query), {"track_name": ["First Track"], "artist_name": ["Artist"],
                                              "album_name": ["Album"], "duration": ["227"]})
        self.assertIn("FedoraTV", request.get_header("User-agent"))
        self.assertIsNone(request.get_header("Authorization"))

    def test_search_rejects_wrong_recordings_and_prefers_timed_lyrics(self):
        synced = "[00:01.00]Words"
        wrong = [dict(LRCLIB_TRACK, trackName="First Track (Live)", syncedLyrics=synced),
                 dict(LRCLIB_TRACK, trackName="First Track (Remix)", syncedLyrics=synced),
                 dict(LRCLIB_TRACK, artistName="Artist Tribute Band", syncedLyrics=synced),
                 dict(LRCLIB_TRACK, trackName="First Track Again", syncedLyrics=synced),
                 dict(LRCLIB_TRACK, albumName="Another Album", syncedLyrics=synced),
                 dict(LRCLIB_TRACK, duration=238, syncedLyrics=synced)]
        self.client.opener.open.side_effect = [
            self.response(wrong[0]),
            self.response([*wrong, dict(LRCLIB_TRACK, plainLyrics="Plain"), dict(LRCLIB_TRACK, syncedLyrics=synced)]),
        ]
        self.assertEqual(self.lookup(), {"synced": True, "lines": [{"start": 1000, "text": "Words"}]})
        calls = self.client.opener.open.call_args_list
        self.assertEqual([urlsplit(call.args[0].full_url).path for call in calls], ["/api/get", "/api/search"])

    def test_plain_lyrics_and_negative_results_are_cached_by_recording(self):
        self.client.opener.open.side_effect = [
            self.response(dict(LRCLIB_TRACK, syncedLyrics="Malformed", plainLyrics="Line one\n\nLine two")),
            self.response([]),
            HTTPError("https://lrclib.net/api/get", 404, "", {}, None),
            self.response([dict(LRCLIB_TRACK, plainLyrics="Wrong album")]),
        ]
        self.assertEqual(self.lookup(), {"synced": False, "lines": [
            {"text": "Line one"}, {"text": ""}, {"text": "Line two"},
        ]})
        self.assertIsNone(self.lookup(album="Another Album"))
        self.assertIsNone(self.lookup(album="Another Album"))
        self.assertIsNone(self.lookup(artist="192.168.50.10"))
        self.assertEqual(self.client.opener.open.call_count, 4)

    def test_rate_limit_blocks_more_calls_and_does_not_cache_a_miss(self):
        headers = Message()
        headers["Retry-After"] = "120"
        self.client.opener.open.side_effect = HTTPError("https://lrclib.net/api/get", 429, "", headers, None)
        with patch.object(music.time, "monotonic", return_value=100):
            with self.assertRaisesRegex(music.MusicError, "temporarily busy"):
                self.lookup()
        self.assertGreaterEqual(self.client.retry_until, 220)
        with patch.object(music.time, "monotonic", return_value=219):
            with self.assertRaisesRegex(music.MusicError, "temporarily busy"):
                self.lookup(album="Another Album")
        self.client.opener.open.assert_called_once()
        self.assertFalse(self.client.cache)

    def test_timeout_can_be_retried_and_does_not_cache_a_miss(self):
        self.client.opener.open.side_effect = [
            URLError(TimeoutError()), self.response(dict(LRCLIB_TRACK, syncedLyrics="[00:02]Recovered")),
        ]
        with self.assertRaises(music.MusicError):
            self.lookup()
        self.assertEqual(self.lookup()["lines"][0]["text"], "Recovered")


class MusicTest(unittest.TestCase):
    def test_auth_uses_subsonic_token_and_never_sends_the_password(self):
        params = music.auth_params("joe", "sesame", "c19b2d")
        self.assertEqual(params["t"], "26719a1196d2a940705a59634eb18eab")
        self.assertNotIn("p", params)

    def test_server_urls(self):
        for url in ("http://192.168.50.10:3000", "http://10.0.0.1", "http://172.16.0.1",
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
                query = parse_qs(url.query, keep_blank_values=True)
                requests.append((url.path, query, self.headers.get("Range")))
                method = Path(url.path).stem
                if method == "getCoverArt":
                    body, mime, status = b"cover", "image/png", 200
                elif method == "stream" and query["id"] == ["42"]:
                    body, mime, status = b"audio", "audio/mpeg", 206
                elif method == "stream":
                    body, mime, status = b'{"error":"Audio file not found"}', "application/json", 404
                else:
                    envelope = {"status": "ok", "version": "1.16.1", "type": "xlab-player",
                                "serverVersion": "1.0.0", "openSubsonic": True, **XLAB_RESULTS.get(method, {})}
                    body = json.dumps({"subsonic-response": envelope}).encode()
                    mime, status = "application/json", 200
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
              TemporaryDirectory() as config_home, patch.dict(os.environ, {"XDG_CONFIG_HOME": config_home}),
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
            saved = control("save", **credentials)
            self.assertTrue(saved["persistent"])
            self.assertEqual(saved["settings"], {"url": origin_url, "username": "joe"})
            secret.assert_called_once_with("save", credentials)
            bridge.client = None
            bridge.config = music.MusicConfig()
            secret.return_value = credentials
            restored = control("restore")
            self.assertEqual(restored["settings"], saved["settings"])
            generation = restored["generation"]
            library = {
                "getAlbumList2": {"type": "newest"}, "getArtists": {}, "getArtist": {"id": "artist"},
                "getAlbum": {"id": "album"}, "getStarred2": {}, "getMusicFolders": {}, "getPlaylists": {},
                "getPlaylist": {"id": "pl-7"}, "search3": {"query": "song"},
                "getLyricsBySongId": {"id": "42"}, "getLyrics": {"artist": "Artist", "title": "First Track"},
            }
            for action, parameters in library.items():
                response = control(action, parameters=parameters)
                self.assertEqual(response["status"], "ok")
                for key, value in XLAB_RESULTS.get(action, {}).items():
                    self.assertEqual(response[key], value)
            bridge.lyrics.opener = Mock()
            bridge.lyrics.opener.open.return_value = io.BytesIO(json.dumps(
                dict(LRCLIB_TRACK, syncedLyrics="[00:02.00]First line")).encode())
            online = control("lrclibLyrics", parameters={"title": "First Track", "artist": "Artist",
                                                         "album": "Album", "duration": 227})
            self.assertEqual(online, {"lyrics": {"synced": True, "lines": [{"start": 2000, "text": "First line"}]}})
            online_request = bridge.lyrics.opener.open.call_args.args[0]
            self.assertEqual(set(parse_qs(urlsplit(online_request.full_url).query)),
                             {"track_name", "artist_name", "album_name", "duration"})
            self.assertNotIn("127.0.0.1", online_request.full_url)
            self.assertNotIn("Authorization", dict(online_request.header_items()))
            self.assertEqual(control("browseSongs", parameters={"offset": 0, "byAlbum": False}),
                             {"songs": [XLAB_TRACK], "nextOffset": None, "byAlbum": False})
            control("scrobble", parameters={"id": "song", "submission": "true"})
            control("getAlbumList2", parameters=library["getAlbumList2"])

            with urlopen(f"{bridge_url}/{generation}/art?id=42", timeout=5) as response:
                self.assertEqual(response.read(), b"cover")
            stream_url = f"{bridge_url}/{generation}/stream?id=42"
            head = Request(stream_url, headers={"Range": "bytes=0-4"}, method="HEAD")
            with urlopen(head, timeout=5) as response:
                self.assertEqual(response.status, 206)
                self.assertEqual(response.headers["Content-Length"], "5")
                self.assertEqual(response.read(), b"")
            stream = Request(stream_url, headers={"Range": "bytes=0-4"})
            with urlopen(stream, timeout=5) as response:
                self.assertEqual(response.status, 206)
                self.assertEqual(response.headers["Content-Range"], "bytes 0-4/10")
                self.assertEqual(response.read(), b"audio")
            with self.assertRaises(HTTPError) as failure:
                control("checkStream", parameters={"id": "43"})
            with failure.exception as response:
                self.assertEqual(json.load(response), {"error": "The server could not find or access the audio file."})

        methods = ["ping"] * 3 + list(library) + ["search3", "scrobble", "getAlbumList2", "getCoverArt",
                                                    "stream", "stream", "stream"]
        self.assertEqual([path for path, _, _ in requests],
                         [f"/subsonic/rest/{method}.view" for method in methods])
        self.assertEqual(requests[-7][1]["query"], ['""'])
        lyrics_queries = {Path(path).stem: query for path, query, _ in requests if "getLyrics" in path}
        self.assertEqual(lyrics_queries["getLyricsBySongId"]["id"], ["42"])
        self.assertEqual(lyrics_queries["getLyrics"]["artist"], ["Artist"])
        self.assertEqual(lyrics_queries["getLyrics"]["title"], ["First Track"])
        self.assertEqual(requests[-2][2], "bytes=0-4")
        self.assertEqual(requests[-1][2], "bytes=0-0")
        for _, query, _ in requests:
            self.assertEqual(query["u"], ["joe"])
            self.assertEqual(query["t"], [music.auth_params("joe", "sesame", query["s"][0])["t"]])
            self.assertNotIn("p", query)

    def test_song_browse_pages_search_and_falls_back_to_album_tracks(self):
        client = music.Client("http://192.168.50.10:3000", "joe", "sesame")
        client.api = Mock(side_effect=[
            {"searchResult3": {"song": [dict(XLAB_TRACK, id=str(i)) for i in range(20)]}},
            {"searchResult3": {"song": [XLAB_TRACK]}},
            {"searchResult3": {"song": []}},
            {"albumList2": {"album": [{"id": XLAB_TRACK["parent"]}] * 5}},
            *[{"album": {"song": XLAB_TRACK}} for _ in range(5)],
            {"albumList2": {"album": []}},
        ])
        self.assertEqual(client.browse_songs(0, False)["nextOffset"], 20)
        self.assertEqual(client.browse_songs(20, False),
                         {"songs": [XLAB_TRACK], "nextOffset": None, "byAlbum": False})
        self.assertEqual(client.browse_songs(0, False),
                         {"songs": [XLAB_TRACK] * 5, "nextOffset": 5, "byAlbum": True})
        self.assertEqual(client.browse_songs(5, True),
                         {"songs": [], "nextOffset": None, "byAlbum": True})
        self.assertEqual(client.api.call_args.args,
                         ("getAlbumList2", {"type": "alphabeticalByName", "size": 5, "offset": 5}))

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
