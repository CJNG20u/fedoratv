# SPDX-License-Identifier: MIT
import importlib.util
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from urllib.error import HTTPError, URLError

ROOT = Path(__file__).resolve().parents[1]


def load(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / "scripts" / f"fedoratv-{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


steam = load("steam")
apps = load("apps")


class SteamTests(unittest.TestCase):
    def test_catalog_filters_to_games_and_normalizes_public_results(self):
        card = steam.CDN + "/620/hash/capsule_231x87.jpg"
        portal = (
            '<a class="search_result_row" href="https://store.steampowered.com/app/620/Portal_2/" '
            'data-ds-appid="620">'
            f'<img src="{card}"><span class="title">Portal &amp; Friends</span>'
            '<div class="discount_final_price free">Free</div></a>'
        )
        bundle = ('<a class="search_result_row" href="https://store.steampowered.com/bundle/1/" '
                  'data-ds-appid="620,400"><span class="title">Bundle</span></a>')
        with patch.object(steam, "fetch", return_value={
                "success": 1, "total_count": 3, "results_html": portal + portal + bundle,
        }) as fetch:
            self.assertEqual(steam.catalog_search("portal"), [
                {"appid": "620", "name": "Portal & Friends", "card": card, "free": True},
            ])
            self.assertEqual(fetch.call_args.args[0], steam.STORE + "/search/results/")
            query = fetch.call_args.args[1]
            self.assertEqual(query["term"], "portal")
            self.assertEqual(query["category1"], 998)
            self.assertEqual(query["count"], 30)
            self.assertNotIn("key", query)

    def test_catalog_empty_malformed_and_offline_are_distinct(self):
        with patch.object(steam, "fetch", return_value={"success": 1, "results_html": ""}):
            self.assertEqual(steam.catalog_search("no such game"), [])
        with patch.object(steam, "fetch", return_value={"success": 1, "results_html": []}):
            with self.assertRaises(ValueError):
                steam.catalog_search("portal")
        with patch.object(steam, "fetch", side_effect=URLError("offline")):
            with self.assertRaises(URLError):
                steam.catalog_search("portal")

    def setUp(self):
        working = TemporaryDirectory()
        self.addCleanup(working.cleanup)
        self.root = Path(working.name)
        for key, value in {"CACHE": self.root / "cache", "CONFIG": self.root / "config/steam.json"}.items():
            change = patch.object(steam, key, value)
            change.start()
            self.addCleanup(change.stop)

    def test_vdf_escapes_comments_and_invalid_files(self):
        value = steam.parse_vdf(r'"LibraryFolders" { "1" { "path" "/run/media/A\"B\\Steam" } } // end')
        self.assertEqual(value["libraryfolders"]["1"]["path"], '/run/media/A"B\\Steam')
        with self.assertRaises(ValueError):
            steam.parse_vdf('"root" { "name"')

    def test_native_flatpak_multiple_drives_and_disconnected_library(self):
        home = self.root / "home"
        data = home / ".local/share"
        native = data / "Steam"
        flatpak = home / f".var/app/{steam.FLATPAK}/.local/share/Steam"
        disk = self.root / "other drive"
        account = "76561198000000000"
        (native / "config").mkdir(parents=True)
        (native / "config/loginusers.vdf").write_text(f'"users" {{ "{account}" {{ "MostRecent" "1" }} }}')
        for library, appid in ((native, 620), (disk, 570), (flatpak, 730)):
            (library / "steamapps/common/Game").mkdir(parents=True)
            (library / f"steamapps/appmanifest_{appid}.acf").write_text(
                f'"AppState" {{ "appid" "{appid}" "name" "Game {appid}" "StateFlags" "4" '
                f'"LastPlayed" "100" "LastOwner" "{account}" "installdir" "Game" }}')
        (native / "steamapps/libraryfolders.vdf").write_text(
            f'"libraryfolders" {{ "1" {{ "path" "{disk}" }} "2" "{self.root / "offline"}" }}')
        (flatpak / "steamapps/appmanifest_11.acf").write_text('"malformed" {')
        art = native / "appcache/librarycache/620/custom/library_hero.jpg"
        art.parent.mkdir(parents=True)
        art.touch()
        with patch.object(steam.shutil, "which", side_effect=lambda name: "/usr/bin/" + name), \
                patch.object(steam.subprocess, "run") as run:
            run.return_value.returncode = 0
            clients = steam.installations(home, data)
        result = steam.local(clients)
        self.assertEqual(result["clients"], ["native", "flatpak"])
        self.assertEqual(result["account"], account)
        games = {game["appid"]: game for game in result["games"]}
        self.assertEqual(set(games), {"620", "570", "730"})
        self.assertEqual(games["620"]["backdrop"], art.as_uri())
        self.assertEqual(games["570"]["lastPlayed"], 100)
        self.assertEqual(games["730"]["lastPlayed"], 0)
        self.assertEqual(games["730"]["client"], "flatpak")

    def test_launches_are_argument_lists_and_missing_steam_is_optional(self):
        clients = [("native", ["/usr/bin/steam"], []),
                   ("flatpak", ["/usr/bin/flatpak", "run", steam.FLATPAK], [])]
        with patch.object(steam.subprocess, "Popen") as start:
            self.assertTrue(steam.launch(clients, "play", "620", "flatpak"))
            self.assertEqual(start.call_args.args[0], clients[1][1] + ["steam://rungameid/620"])
            self.assertTrue(steam.launch(clients, "install", "620"))
            self.assertEqual(start.call_args.args[0], clients[0][1] + ["steam://install/620"])
            self.assertTrue(steam.launch(clients, "bigpicture"))
            self.assertEqual(start.call_args.args[0][-1], "-bigpicture")
            self.assertFalse(steam.launch(clients, "play", "620; bad"))
            self.assertFalse(steam.launch([], "bigpicture"))
        with patch.object(steam.shutil, "which", return_value=None):
            self.assertEqual(steam.local(steam.installations(self.root, self.root))["clients"], [])

    def test_desktop_shortcuts_use_existing_scanner_and_manual_executables(self):
        for filename, name, command in (
            ("custom.desktop", "Heroic shortcut", "xdg-open heroic://launch/gog/123"),
            ("my-lutris-entry.desktop", "Lutris shortcut", "lutris lutris:rungameid/13"),
            ("moonlight-qt.desktop", "Moonlight", "moonlight"),
            ("minecraft-launcher.desktop", "Minecraft", "minecraft-launcher"),
        ):
            (self.root / filename).write_text(f"[Desktop Entry]\nType=Application\nName={name}\nExec={command}\n")
        with patch.object(apps, "DIRS", [self.root]), patch.object(apps.sys, "stdout") as output:
            apps.main()
        scanned = json.loads("".join(call.args[0] for call in output.write.call_args_list))
        self.assertEqual(len(scanned), 4)
        self.assertEqual(sum(item["categories"] == ["Game"] for item in scanned), 2)
        program = self.root / "A Game"
        program.touch(mode=0o700)
        self.assertEqual(steam.shortcut(str(program))["executable"], str(program))
        self.assertEqual(steam.shortcut("relative"), {})

    def test_cache_falls_back_offline_and_artwork_keeps_original_bytes(self):
        artwork = b"original image bytes"
        with patch.object(steam, "fetch", side_effect=[OSError(), OSError(), artwork]) as fetch:
            url = steam.cache_art("620", "backdrop", steam.ASSETS["backdrop"])
        self.assertTrue(url.endswith("library_hero.png"))
        self.assertEqual((steam.CACHE / "620-library_hero.png").read_bytes(), artwork)
        self.assertEqual(fetch.call_count, 3)
        with patch.object(steam, "fetch", side_effect=OSError("offline")):
            self.assertEqual(steam.cache_art("620", "backdrop", steam.ASSETS["backdrop"]), url)
            self.assertEqual(steam.cache_art("620", "logo", steam.ASSETS["logo"]), "")
        steam.atomic(steam.CACHE / "sample.json", b'{"description": "Saved"}')

        def offline():
            raise OSError("offline")

        self.assertEqual(steam.cached("sample", 0, offline), {"description": "Saved"})
        self.assertEqual(steam.cached("absent", 0, offline), {})

    def test_public_discovery_survives_independent_store_and_chart_failures(self):
        capsule = "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/620/hash/header.jpg"
        entry = {"id": 620, "name": "Portal 2", "type": 0, "header_image": capsule}
        payload = {key: {"items": [entry, entry]} for key in ("top_sellers", "specials", "new_releases")}

        def fetch(url, query=None, image=False):
            if url.endswith("featuredcategories"):
                return payload
            if "ISteamChartsService" in url:
                return {"response": {"ranks": [{"appid": 620}]}}
            return {"620": {"success": True, "data": {"name": "Portal 2", "type": "game", "header_image": capsule}}}

        with patch.object(steam, "fetch", side_effect=fetch):
            live = steam.public("refresh")
        self.assertEqual(set(live["rows"]), {"popular", "top_sellers", "specials", "new_releases"})
        self.assertEqual(live["rows"]["new_releases"], [{"appid": "620", "name": "Portal 2", "card": capsule}])
        self.assertEqual(live["issues"], {})
        with patch.object(steam, "fetch", side_effect=URLError("offline")) as request:
            self.assertEqual(steam.public("cache"), live)
            request.assert_not_called()
            offline = steam.public("refresh")
        self.assertEqual(offline["rows"], live["rows"])
        self.assertEqual(offline["issues"], {"charts": "network", "store": "network"})

        def store_only(url, *args):
            if "ISteamChartsService" in url:
                raise HTTPError(url, 503, "Unavailable", {}, None)
            return {"specials": {"items": []}, "top_sellers": payload["top_sellers"]}

        with patch.object(steam, "fetch", side_effect=store_only):
            partial = steam.public("refresh")
        self.assertEqual(partial["rows"]["specials"], [])
        self.assertEqual(partial["rows"]["popular"], live["rows"]["popular"])
        self.assertEqual(partial["rows"]["new_releases"], live["rows"]["new_releases"])
        self.assertEqual(partial["issues"], {"store": "partial", "charts": "http-503"})

    def test_official_hashed_header_fallback_is_cached(self):
        capsule = "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/620/hash/header.jpg"
        with patch.object(steam, "details", return_value={"header": capsule}), \
                patch.object(steam, "cache_art", return_value=""), \
                patch.object(steam, "fetch", return_value=b"image") as fetch:
            result = steam.assets("620", ["backdrop", "logo", "portrait"])
        fetch.assert_called_once_with(capsule, image=True)
        self.assertTrue(result["card"].endswith("620-header.jpg"))
        self.assertEqual((steam.CACHE / "620-header.jpg").read_bytes(), b"image")

    def test_private_account_and_credential_permissions(self):
        steam.atomic(steam.CONFIG, json.dumps({"user": "76561198000000000", "key": "example"}).encode())
        self.assertEqual(steam.CONFIG.stat().st_mode & 0o777, 0o600)
        with patch.object(steam, "fetch", return_value={"response": {}}):
            self.assertEqual(steam.personal(test=True), {"status": "private"})
        with patch.object(steam, "fetch", return_value={"response": {"game_count": 0}}):
            self.assertEqual(steam.personal(test=True), {"status": "connected", "owned": [], "recent": []})
        self.assertEqual(steam.main(["clear"]), {"status": "cleared"})
        self.assertEqual(steam.personal(), {"status": "unconfigured"})


if __name__ == "__main__":
    unittest.main()
