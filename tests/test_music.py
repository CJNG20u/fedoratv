# SPDX-FileCopyrightText: 2026 fedoratv contributors
# SPDX-License-Identifier: MIT
import importlib.util
import io
import json
from pathlib import Path
import unittest
from unittest.mock import Mock, patch
from urllib.error import HTTPError
from urllib.parse import parse_qs, urlsplit

spec = importlib.util.spec_from_file_location("music", Path(__file__).parents[1] / "scripts/fedoratv-music.py")
music = importlib.util.module_from_spec(spec)
spec.loader.exec_module(music)


class MusicTest(unittest.TestCase):
    def test_auth_uses_subsonic_token_and_never_sends_the_password(self):
        params = music.auth_params("joe", "sesame", "c19b2d")
        self.assertEqual(params["t"], "26719a1196d2a940705a59634eb18eab")
        self.assertNotIn("p", params)
        for url in ("http://invalid", "https://user:p@example.org", "https://example.org?secret=x",
                    "https://", "https://example.org:bad"):
            with self.assertRaises(music.MusicError):
                music.Client(url, "joe", "sesame")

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
