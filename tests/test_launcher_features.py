# SPDX-License-Identifier: MIT
import importlib
from pathlib import Path
import re
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
playback = importlib.import_module("fedoratv-history")
search = importlib.import_module("fedoratv-search")
update = importlib.import_module("fedoratv-update")
prepare = importlib.import_module("prepare-homescreen")
ROOT = Path(__file__).resolve().parents[1]


class HomescreenStabilityTests(unittest.TestCase):
    def test_no_native_color_extractors_in_fedoratv_qml(self):
        paths = list((ROOT / "plasma").rglob("*.qml"))
        self.assertTrue(paths)
        for path in paths:
            with self.subTest(path=path.relative_to(ROOT)):
                self.assertNotRegex(path.read_text(), r"\bImageColors\b")

    def test_stage_removes_stock_extractors_and_update_discards_stale_qml(self):
        with tempfile.TemporaryDirectory() as directory:
            parent = Path(directory)
            staged = parent / "stage"
            staged.mkdir()
            for filename, palette_id, props in (
                ("StartupFeedbackWindow.qml", "colorGenerator", "source: icon.source"),
                ("IconDelegate.qml", "imagePalette", "readonly property bool useColors: true"),
            ):
                (staged / filename).write_text(
                    f"Item {{\n    Kirigami.ImageColors {{\n        id: {palette_id}\n"
                    f"        {props}\n    }}\n}}\n")
            installed = parent / "installed"
            installed.mkdir()
            stale = installed / "Stale.qml"
            stale.write_text("Item { Kirigami.ImageColors {} }")
            settings = parent / "settings"
            settings.write_text("preserved")

            prepare.prepare(staged)
            update.replace(staged, installed)
            self.assertFalse(stale.exists())
            self.assertEqual(settings.read_text(), "preserved")
            for path in installed.rglob("*.qml"):
                self.assertNotRegex(path.read_text(), r"\bImageColors\b")
                self.assertIn("readonly property color dominant:", path.read_text())

    def test_stage_rejects_unknown_extractor(self):
        with tempfile.TemporaryDirectory() as directory:
            staged = Path(directory)
            (staged / "Unknown.qml").write_text("Item { Alias.ImageColors {} }")
            with self.assertRaisesRegex(ValueError, re.escape("Unknown.qml")):
                prepare.prepare(staged)



class PlaybackTests(unittest.TestCase):
    def test_episode_links_and_progress_follow_export(self):
        episode = {"titlePath": "series/tt123", "episode": "2:7", "title": "Show",
                   "position": 300, "duration": 1200, "updated": 120}
        other = dict(episode, episode="2:8", watched=True)
        rows = playback.history({"version": 1, "profile": "2", "items": [
            episode, dict(episode, position=400, updated=100), other,
            dict(episode, titlePath="movie/tt123"), dict(episode, episode="bad"),
        ]})
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["resume"], "xflowlab://playback/v1/resume/2/series/tt123/2:7")
        self.assertEqual(rows[0]["restart"], "xflowlab://playback/v1/restart/2/series/tt123/2:7")
        self.assertEqual(rows[0]["progress"], 0.25)
        self.assertEqual(rows[0]["remaining"], 15)

    def test_completed_duplicate_and_missing_capability(self):
        row = {"titlePath": "movie/tt123", "title": "Movie",
               "position": 100, "duration": 900, "updated": 100}
        self.assertEqual(playback.history({"profile": "a", "items": [row]}), [])
        self.assertEqual(playback.history({"profile": "a", "version": 1,
                                          "items": [row, dict(row, watched=True, updated=101)]}), [])


class SearchTests(unittest.TestCase):
    def test_cinemeta_encodes_query_and_keeps_imdb_identity(self):
        with patch.object(search.feed, "get_json", return_value={"metas": [
            {"id": "tt123", "name": "Movie", "releaseInfo": "2001", "poster": "https://example.com/art"},
            {"id": "other", "name": "Unlaunchable"},
        ]}) as get:
            self.assertEqual(search.titles("movie", "A/B & C")[0]["imdbId"], "tt123")
            self.assertIn("/movie/top/search=A%2FB%20%26%20C.json", get.call_args.args[0])

    def test_youtube_retains_video_identity_without_cookies(self):
        response = b'{"contents": {"videoRenderer": {"videoId":"abc123def45","title":{"simpleText":"Video"}}}}'
        with patch.object(search.yt, "web_client", return_value=("2.0", "key")), \
                patch.object(search.yt, "request", return_value=response) as request:
            self.assertEqual(search.videos("video")[0]["url"], "https://www.youtube.com/watch?v=abc123def45")
            self.assertNotIn("Cookie", request.call_args.args[2])


class UpdateTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        base = Path(temp.name)
        self.state = base / "update"
        self.state.mkdir()
        self.stage = base / "stage"
        self.stage.mkdir()
        self.code = base / "code"
        self.marker = base / "marker"
        self.credentials = base / "cookies"
        self.credentials.write_text("secret")
        self.code.write_text("old code")
        self.marker.write_text("version=old")
        (self.stage / "code").write_text("new code")
        (self.stage / "installed").write_text("version=new")
        patcher = patch.multiple(update, STATE=self.state, PATHS={"code": self.code, "installed": self.marker})
        patcher.start()
        self.addCleanup(patcher.stop)

    @patch.object(update, "command")
    def test_success_and_manual_rollback_preserve_user_data(self, _):
        update.transaction(self.stage)
        self.assertEqual(self.code.read_text(), "new code")
        self.assertFalse((self.state / "previous/cookies").exists())
        update.transaction(self.state / "previous", rollback=True)
        self.assertEqual(update.version(), "old")
        self.assertEqual(self.code.read_text(), "old code")
        self.assertEqual(self.credentials.read_text(), "secret")

    @patch.object(update, "command", side_effect=[RuntimeError("reload failed"), None])
    def test_failed_apply_automatically_restores_installation(self, _):
        with self.assertRaisesRegex(RuntimeError, "reload failed"):
            update.transaction(self.stage)
        self.assertEqual(self.code.read_text(), "old code")
        self.assertEqual(update.version(), "old")
        self.assertFalse((self.state / "transaction").exists())

    def test_validation_failure_leaves_previous_installation_untouched(self):
        revision = "a" * 40
        update.write(self.state / "checked.json", '{"latest": "' + revision + '"}')
        responses = ["", "", revision, "", RuntimeError("Validation failed")]
        with patch.object(update, "command", side_effect=responses), patch.object(update.shutil, "which"):
            with self.assertRaisesRegex(RuntimeError, "Validation failed"):
                update.install(revision)
        self.assertEqual(self.code.read_text(), "old code")
        self.assertFalse((self.state / "previous").exists())

    def test_install_requires_exact_checked_commit(self):
        update.write(self.state / "checked.json", '{"latest": "' + "a" * 40 + '"}')
        with patch.object(update, "command") as command:
            with self.assertRaisesRegex(RuntimeError, "Check for updates"):
                update.install("b" * 40)
            command.assert_not_called()
