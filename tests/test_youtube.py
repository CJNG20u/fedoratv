# SPDX-FileCopyrightText: 2026 fedoratv contributors
# SPDX-License-Identifier: MIT
import importlib.util
import json
import stat
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

spec = importlib.util.spec_from_file_location(
    "youtube_provider", Path(__file__).resolve().parents[1] / "scripts/fedoratv-youtube.py")
youtube = importlib.util.module_from_spec(spec)
spec.loader.exec_module(youtube)

NOW = 1700000000
VIDEO = "dQw4w9WgXcQ"
OTHER = "abcdefghijk"
COOKIES = (
    b"# Netscape HTTP Cookie File\n"
    b"#HttpOnly_.youtube.com\tTRUE\t/\tTRUE\t0\tLOGIN_INFO\tfixture-login\n"
    b".youtube.com\tTRUE\t/\tTRUE\t1750000000\tSAPISID\tfixture-sid\n"
    b".third-party.example\tTRUE\t/\tTRUE\t0\tSID\tfixture-other-site\n"
    b".youtube.com.example\tTRUE\t/\tTRUE\t0\tSID\tfixture-lookalike\n"
)
IMAGE = f"https://i.ytimg.com/vi/{VIDEO}/hqdefault.jpg"


def response(logged_out=False):
    return {
        "responseContext": {"mainAppWebResponseContext": {"loggedOut": logged_out}},
        "contents": {"richGridRenderer": {"contents": [
            {"richItemRenderer": {"content": {"videoRenderer": {
                "videoId": VIDEO,
                "title": {"runs": [{"text": "Home video"}]},
                "ownerText": {"simpleText": "Creator"},
                "lengthText": {"simpleText": "4:20"},
                "thumbnail": {"thumbnails": [{"url": IMAGE + "?tracking=fixture"}]},
            }}}},
            {"richItemRenderer": {"content": {"lockupViewModel": {
                "contentId": OTHER,
                "contentType": "LOCKUP_CONTENT_TYPE_VIDEO",
                "metadata": {"lockupMetadataViewModel": {
                    "title": {"content": "Another video"},
                    "metadata": {"contentMetadataViewModel": {"metadataRows": [
                        {"metadataParts": [{"text": {"content": "Another creator"}}]}
                    ]}},
                }},
                "contentImage": {"thumbnailViewModel": {
                    "image": {"sources": [{"url": "https://third-party.example/image"}]},
                    "overlays": [{"thumbnailBadgeViewModel": {"text": "1:02:03"}}],
                }},
            }}}},
        ]}},
    }


class YouTubeProviderTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name) / "youtube"
        for patcher in (patch.object(youtube, "ROOT", self.root), patch.object(youtube.time, "time", return_value=NOW)):
            patcher.start()
            self.addCleanup(patcher.stop)

    def test_request_context_signing_and_renderer_metadata(self):
        with patch.object(youtube, "request", side_effect=[
            b'ytcfg.set({"INNERTUBE_CLIENT_VERSION":"2.20261130.00.00","INNERTUBE_API_KEY":"fixture"});',
            json.dumps(response()).encode()
        ]) as request:
            items = youtube.fetch(COOKIES, NOW)
        get, post = request.call_args_list
        self.assertEqual(get.args[:2], ("GET", "/"))
        self.assertNotIn("Cookie", get.args[2])
        method, path, headers, body = post.args
        self.assertEqual(method, "POST")
        self.assertTrue(path.startswith("/youtubei/v1/browse?"))
        self.assertEqual(json.loads(body)["browseId"], "FEwhat_to_watch")
        self.assertEqual(json.loads(body)["context"]["client"]["clientVersion"], headers["X-YouTube-Client-Version"])
        self.assertRegex(headers["Authorization"], r"^SAPISIDHASH 1700000000_[0-9a-f]{40}$")
        self.assertIn("LOGIN_INFO=fixture-login", headers["Cookie"])
        self.assertNotIn("fixture-other-site", headers["Cookie"])
        self.assertNotIn("fixture-lookalike", headers["Cookie"])
        self.assertEqual(items, [
            {"id": VIDEO, "title": "Home video", "channel": "Creator", "duration": "4:20", "thumbnail": IMAGE},
            {"id": OTHER, "title": "Another video", "channel": "Another creator",
             "duration": "1:02:03", "thumbnail": ""},
        ])

    def test_public_results_and_empty_feed_do_not_pass_authentication_test(self):
        for payload, code in ((response(True), "rejected"), (response(None), "unverified"),
                              ({"responseContext": response()["responseContext"]}, "empty")):
            with self.subTest(code=code), self.assertRaisesRegex(youtube.FeedError, code):
                youtube.parse_home(payload)

    def test_fixed_tls_origin_and_redirect_rejection(self):
        with patch.object(youtube.http.client, "HTTPSConnection") as connection:
            connection.return_value.getresponse.return_value.status = 302
            with self.assertRaisesRegex(youtube.FeedError, "network"):
                youtube.request("POST", "/youtubei/v1/browse", {"Cookie": "fixture"})
            connection.assert_called_once_with("www.youtube.com", timeout=8)
            connection.return_value.request.assert_called_once()
            connection.return_value.close.assert_called_once()

    def test_expired_credentials_and_non_youtube_cookie_rejection(self):
        expired = COOKIES.replace(b"1750000000", b"1600000000")
        for raw, code in ((expired, "expired"), (COOKIES.replace(b".youtube.com\t", b".example.com\t"), "missing_auth"),
                          (b"invalid", "invalid_cookies")):
            with self.subTest(code=code), self.assertRaisesRegex(youtube.FeedError, code):
                youtube.fetch(raw, NOW)

    def test_paste_test_save_cache_toggle_and_clear(self):
        with patch.object(youtube, "choose_credentials", return_value=COOKIES), \
             patch.object(youtube, "fetch", return_value=youtube.parse_home(response())) as fetch:
            self.assertEqual(youtube.operation("paste")["code"], "staged")
            self.assertFalse(youtube.operation("status")["enabled"])
            self.assertEqual(youtube.operation("feed"), {})
            self.assertEqual(youtube.operation("test")["code"], "authenticated")
            self.assertTrue(youtube.operation("save")["enabled"])
            self.assertEqual(youtube.operation("feed")["items"][0]["id"], VIDEO)
            self.assertEqual(fetch.call_count, 1)
            self.assertEqual(stat.S_IMODE(self.root.stat().st_mode), 0o700)
            self.assertEqual(stat.S_IMODE((self.root / "cookies.txt").stat().st_mode), 0o600)
            self.assertNotIn(b"third-party", (self.root / "cookies.txt").read_bytes())
            self.assertFalse(youtube.operation("toggle")["enabled"])
            self.assertEqual(youtube.operation("feed"), {})
            self.assertTrue(youtube.operation("toggle")["enabled"])
            self.assertEqual(youtube.operation("clear")["code"], "cleared")
            self.assertFalse((self.root / "cookies.txt").exists())
            self.assertFalse((self.root / "state.json").exists())
            self.assertEqual(youtube.operation("feed"), {})

    def test_backoff_retries_and_replacement_credentials_bypass_old_state(self):
        fetch = Mock(side_effect=[youtube.FeedError("network"), youtube.FeedError("network"),
                                  youtube.parse_home(response())])
        with youtube.locked(), patch.object(youtube, "fetch", fetch):
            initial = youtube.refresh(COOKIES, "state.json", NOW)
            self.assertEqual(initial["next"], NOW + 900)
            self.assertEqual(youtube.refresh(COOKIES, "state.json", NOW + 10), initial)
            second = youtube.refresh(COOKIES, "state.json", NOW + 900)
            self.assertEqual(second["next"], NOW + 2700)
            result = youtube.refresh(COOKIES.replace(b"fixture-sid", b"new-value"), "state.json", NOW + 901)
            self.assertEqual(result["code"], "authenticated")
            self.assertEqual(fetch.call_count, 3)

    def test_private_storage_rejects_permissions_and_symlinks(self):
        self.root.mkdir(mode=0o755)
        with self.assertRaisesRegex(youtube.FeedError, "storage"):
            youtube.operation("status")
        self.root.chmod(0o700)
        target = self.root / "elsewhere"
        target.write_bytes(COOKIES)
        (self.root / "cookies.txt").symlink_to(target)
        with self.assertRaises(OSError):
            youtube.operation("status")
