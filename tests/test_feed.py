import runpy
import struct
import tempfile
import zlib
import unittest
from pathlib import Path
from unittest.mock import MagicMock, Mock, patch


FEED = Path(__file__).resolve().parents[1] / "scripts/fedoratv-feed.py"


class TitleFeedTest(unittest.TestCase):
    def setUp(self):
        self.feed = runpy.run_path(str(FEED))
        self.title_item = self.feed["title_item"]
        artwork = patch.dict(self.title_item.__globals__, {
            "fetch_image": lambda *args: "image.jpg",
            "fetch_backdrop": lambda url: "backdrop.jpg" if url else "",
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

        hero = self.title_item(movie, "Cinemeta")
        pick = self.title_item(series, "Cinemeta")
        self.assertEqual((hero["type"], hero["imdbId"], hero["tmdbId"]), ("movie", "tt0133093", "603"))
        self.assertEqual((pick["type"], pick["imdbId"]), ("series", "tt0944947"))
        self.assertEqual(pick["deeplink"], "stremio:///detail/series/tt0944947")

    def test_top_pick_retains_full_backdrop_and_matching_logo(self):
        with patch.dict(self.title_item.__globals__, {
            "fetch_image": lambda url, *args: url,
            "fetch_backdrop": lambda url: url,
            "make_card": lambda key, *args: key,
        }):
            item = self.title_item({"id": "tt123", "name": "Current title", "type": "movie",
                                    "background": "tt123-bg.jpg", "logo": "tt123-logo.png"}, "Cinemeta")
            self.assertEqual((item["backdrop"], item["logo"]), ("tt123-bg.jpg", "tt123-logo.png"))
            renamed = self.title_item({"id": "tt123", "name": "Old title", "type": "movie",
                                       "background": "tt123-bg.jpg", "logo": "tt123-logo.png"}, "Cinemeta")
            self.assertNotEqual(item["card"], renamed["card"])

    def test_addon_uses_catalog_type_and_namespaced_tmdb_id(self):
        item = self.title_item({"id": "tmdb:tv:1399", "name": "Game of Thrones"}, "Addon", "series")
        self.assertEqual((item["type"], item["imdbId"], item["tmdbId"]), ("series", "", "1399"))

    def test_external_imdb_id_and_unqualified_id(self):
        item = self.title_item({"id": "603", "external_ids": {"imdb_id": "tt0133093"}}, "Addon", "movie")
        self.assertEqual((item["imdbId"], item["tmdbId"]), ("tt0133093", ""))

    def test_ignores_invalid_ids(self):
        item = self.title_item({"id": "local:42", "imdbId": "tt1/2", "tmdb_id": -1}, "Addon")
        self.assertEqual((item["type"], item["imdbId"], item["tmdbId"], item["deeplink"]), ("", "", "", ""))


class BackdropCacheTest(unittest.TestCase):
    def test_keeps_original_4k_bytes_and_does_not_reuse_720p_cache(self):
        feed = runpy.run_path(str(FEED))
        fetch = feed["fetch_backdrop"]
        url = "https://example.com/backdrop.png"

        def chunk(name, data):
            return (struct.pack(">I", len(data)) + name + data
                    + struct.pack(">I", zlib.crc32(name + data)))

        # A lossless 4K grayscale fixture with a different format from the old JPEG.
        width, height = 3840, 2160
        original = (b"\x89PNG\r\n\x1a\n"
                    + chunk(b"IHDR", struct.pack(">2I5B", width, height, 8, 0, 0, 0, 0))
                    + chunk(b"IDAT", zlib.compress(bytes((width + 1) * height)))
                    + chunk(b"IEND", b""))
        with tempfile.TemporaryDirectory() as directory:
            cache = Path(directory)
            images = cache / "img"
            images.mkdir()
            legacy = images / feed["cache_name"](url + str((1280, 720)), ".jpg")
            legacy.write_bytes(b"old cropped backdrop")
            download = Mock(return_value=original)
            decoder = Mock()
            decoder.open.return_value = MagicMock()
            with patch.dict(fetch.__globals__, {
                "IMG": images, "BACKDROPS": cache / "backdrops-v1",
                "get": download, "pil": lambda: (decoder,),
            }):
                result = Path(fetch(url))
                self.assertEqual(result.parent, cache / "backdrops-v1")
                self.assertEqual(result.read_bytes(), original)
                self.assertEqual(struct.unpack(">2I", result.read_bytes()[16:24]), (3840, 2160))
                self.assertEqual(Path(fetch(url)), result)
                download.assert_called_once_with(url)
                decoder.open.return_value.__enter__.return_value.verify.assert_called_once()


class YouTubeFeedTest(unittest.TestCase):
    def test_personalized_and_public_fallback(self):
        row = runpy.run_path(str(FEED))["youtube_row"]
        item = {"id": "dQw4w9WgXcQ", "title": "Personal", "channel": "Channel",
                "thumbnail": "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg", "duration": "12:34"}
        for recommendations, expected in (([item], "personalized"), ([], "public")):
            with self.subTest(expected=expected), patch.dict(row.__globals__, {
                "personalized_youtube": lambda: recommendations,
                "yt_from_piped": lambda: [],
                "yt_from_invidious": lambda: [],
                "yt_from_rss": Mock(return_value=[("abcdefghijk", "Public", "")]),
                "youtube_cards": Mock(side_effect=lambda vids, title, source: (title, source)),
            }):
                title, source = row()
                self.assertEqual(source, expected)
                self.assertEqual(title, "Recommended on YouTube" if recommendations else "Trending on YouTube")
                public = row.__globals__["yt_from_rss"]
                if recommendations:
                    public.assert_not_called()
                    self.assertEqual(row.__globals__["youtube_cards"].call_args.args[0][0][-1], "12:34")
                else:
                    public.assert_called_once()
