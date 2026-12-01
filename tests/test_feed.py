import runpy
import unittest
from pathlib import Path
from unittest.mock import patch


FEED = Path(__file__).resolve().parents[1] / "scripts/fedoratv-feed.py"


class TitleFeedTest(unittest.TestCase):
    def setUp(self):
        self.feed = runpy.run_path(str(FEED))
        self.title_item = self.feed["title_item"]
        artwork = patch.dict(self.title_item.__globals__, {
            "fetch_image": lambda *args: "image.jpg",
            "make_card": lambda *args: "card.jpg",
        })
        artwork.start()
        self.addCleanup(artwork.stop)

    def test_cinemeta_preserves_catalog_type_and_both_ids(self):
        def catalog(url):
            if "/movie/" in url:
                return {"metas": [{"id": "tt0133093", "name": "The Matrix", "background": "art", "tmdbId": 603}]}
            return {"metas": [{"id": "tt0944947", "name": "Game of Thrones", "background": "art"}]}

        with patch.dict(self.title_item.__globals__, {"get_json": catalog}):
            movie, series = self.feed["cinemeta_items"]()

        hero = self.title_item(movie, "Stremio", True)
        pick = self.title_item(series, "Stremio", False)
        self.assertEqual((hero["type"], hero["imdbId"], hero["tmdbId"]), ("movie", "tt0133093", "603"))
        self.assertEqual((pick["type"], pick["imdbId"]), ("series", "tt0944947"))
        self.assertEqual(pick["deeplink"], "stremio:///detail/series/tt0944947")

    def test_addon_uses_catalog_type_and_namespaced_tmdb_id(self):
        item = self.title_item({"id": "tmdb:tv:1399", "name": "Game of Thrones"}, "Addon", False, "series")
        self.assertEqual((item["type"], item["imdbId"], item["tmdbId"]), ("series", "", "1399"))

    def test_external_imdb_id_and_unqualified_id(self):
        item = self.title_item({"id": "603", "external_ids": {"imdb_id": "tt0133093"}}, "Addon", False, "movie")
        self.assertEqual((item["imdbId"], item["tmdbId"]), ("tt0133093", ""))

    def test_ignores_invalid_ids(self):
        item = self.title_item({"id": "local:42", "imdbId": "tt1/2", "tmdb_id": -1}, "Addon", False)
        self.assertEqual((item["type"], item["imdbId"], item["tmdbId"], item["deeplink"]), ("", "", "", ""))


class XlabytTest(unittest.TestCase):
    def setUp(self):
        self.feed = runpy.run_path(str(FEED))

    def test_watch_route_keeps_tv_mode_and_canonical_video(self):
        watch = self.feed["xlabyt_watch_url"]
        self.assertEqual(watch("http://192.168.1.100:5000/?tv=1", "dQw4w9WgXcQ"),
                         "http://192.168.1.100:5000/watch?url=https%3A%2F%2Fwww.youtube.com"
                         "%2Fwatch%3Fv%3DdQw4w9WgXcQ&tv=1")
        with self.assertRaises(ValueError):
            watch("https://localhost", "id&tv=0")

    def test_invalid_server_addresses(self):
        parse = self.feed["xlabyt_base"]
        for address in ("file:///tmp/test", "http://user:pass@localhost", "http://localhost:65536",
                        "http://localhost:0", "http://localhost/#watch", "https://[::1]bad",
                        "http://localhost?token=value", "https://localhost\\@example.org"):
            with self.subTest(address=address), self.assertRaises(ValueError):
                parse(address)
        self.assertEqual(parse("https://[::1]:5000/?tv=1"), "https://[::1]:5000")

    def test_browser_app_mode_uses_argument_vector(self):
        open_video = self.feed["open_xlabyt"]
        with patch.dict(open_video.__globals__, {"xlabyt_setting": lambda key: "http://localhost:5000"}), \
             patch("subprocess.check_output", return_value="chromium.desktop\n"), \
             patch("subprocess.Popen") as launch:
            open_video("dQw4w9WgXcQ")
        self.assertEqual(launch.call_args.args[0],
                         ["chromium", "--app=http://localhost:5000/watch?url=https%3A%2F%2Fwww.youtube.com"
                          "%2Fwatch%3Fv%3DdQw4w9WgXcQ&tv=1"])
