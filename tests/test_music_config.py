# SPDX-License-Identifier: MIT
import importlib.util
import json
import os
from pathlib import Path
import stat
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from test_music import music

ROOT = Path(__file__).resolve().parents[1]
CREDENTIALS = {"url": "http://192.168.50.10:3000", "username": "test-listener", "password": "test-only-password"}


class MusicConfigTest(unittest.TestCase):
    def setUp(self):
        temporary = self.enterContext(tempfile.TemporaryDirectory())
        self.home = Path(temporary)
        self.config = self.home / "config"
        self.enterContext(patch.dict(os.environ, {"XDG_CONFIG_HOME": str(self.config),
                                                 "XDG_DATA_HOME": str(self.home / "data"),
                                                 "HOME": str(self.home)}))
        self.store = music.MusicConfig()
        self.file = self.store.directory / self.store.filename
        self.keyring_available = False
        self.keyring_record = None
        self.enterContext(patch.object(music, "secret_operation", side_effect=self.keyring))

    def keyring(self, action, value=None):
        if not self.keyring_available:
            return None
        if action == "save":
            self.keyring_record = value
            return True
        if action == "clear":
            self.keyring_record = None
            return True
        return self.keyring_record

    def test_fresh_save_restarts_with_owner_only_fallback(self):
        self.assertEqual(self.store.load(), (None, {}))
        self.assertFalse(self.file.exists())
        self.assertEqual(self.store.save(CREDENTIALS), "file")
        self.assertEqual(stat.S_IMODE(self.file.stat().st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(self.file.parent.stat().st_mode), 0o700)
        self.assertEqual(music.MusicConfig().load(), (CREDENTIALS, music.MusicConfig.public(CREDENTIALS)))

    def test_default_and_relative_xdg_use_home(self):
        with patch.dict(os.environ, {"XDG_CONFIG_HOME": "relative"}):
            self.assertEqual(music.MusicConfig().directory, self.home / ".config/fedoratv")
        with patch.dict(os.environ, {"XDG_CONFIG_HOME": ""}):
            self.assertEqual(music.MusicConfig().directory, self.home / ".config/fedoratv")

    def test_migrates_legacy_keyring_and_keeps_password_out_of_config(self):
        self.keyring_available = True
        self.keyring_record = CREDENTIALS
        self.assertEqual(self.store.load()[0], CREDENTIALS)
        self.assertEqual(json.loads(self.file.read_text()),
                         dict(music.MusicConfig.public(CREDENTIALS), storage="keyring"))
        self.assertEqual(self.keyring_record, CREDENTIALS)
        self.keyring_available = False
        self.assertEqual(music.MusicConfig().load(), (None, music.MusicConfig.public(CREDENTIALS)))
        self.keyring_available = True
        self.assertEqual(self.store.load()[0], CREDENTIALS)

    def test_fallback_is_authoritative_and_can_move_to_keyring(self):
        self.keyring_record = dict(CREDENTIALS, password="old-password")
        self.store.save(CREDENTIALS)
        self.keyring_available = True
        self.assertEqual(self.store.load()[0], CREDENTIALS)
        self.assertEqual(self.keyring_record, CREDENTIALS)
        self.assertNotIn("password", json.loads(self.file.read_text()))

    def test_explicit_forget_blocks_legacy_restore_until_keyring_can_be_cleared(self):
        self.keyring_record = CREDENTIALS
        self.store.save(CREDENTIALS)
        self.assertFalse(self.store.forget())
        self.assertNotIn("password", json.loads(self.file.read_text()))
        self.assertEqual(music.MusicConfig().load(), (None, {}))
        self.keyring_available = True
        self.assertEqual(music.MusicConfig().load(), (None, {}))
        self.assertIsNone(self.keyring_record)
        self.assertEqual(self.store.read(), {"storage": "forgotten"})

    def test_refuses_symlink_instead_of_accessing_its_target(self):
        self.file.parent.mkdir(parents=True)
        target = self.home / "unrelated"
        target.write_text("keep")
        self.file.symlink_to(target)
        with self.assertRaises(music.MusicError):
            self.store.load()
        with self.assertRaises(music.MusicError):
            self.store.save(CREDENTIALS)
        self.assertEqual(target.read_text(), "keep")

    def test_restore_offline_and_blank_password_only_for_same_server(self):
        self.store.save(CREDENTIALS)
        handler = music.Handler.__new__(music.Handler)
        handler.server = SimpleNamespace(config=self.store, controls=None, client=None, generation="")
        with patch.object(music.Client, "api", side_effect=music.MusicError("Server offline.")):
            self.assertEqual(handler.configure("restore", {}),
                             {"settings": music.MusicConfig.public(CREDENTIALS), "error": "Server offline."})
        self.assertEqual(self.store.load()[0], CREDENTIALS)
        with patch.object(music.Client, "api"):
            reused = handler.configure("save", dict(CREDENTIALS, password=""))
            self.assertEqual(reused["settings"], music.MusicConfig.public(CREDENTIALS))
            self.assertEqual(handler.server.client.password, CREDENTIALS["password"])
            with self.assertRaisesRegex(music.MusicError, "username and password"):
                handler.configure("test", dict(CREDENTIALS, url="http://192.168.1.101", password=""))
        handler.configure("disconnect", {})
        self.assertEqual(handler.configure("restore", {}), {})
        self.assertIsNone(handler.server.client)

    def test_upgrade_and_rollback_leave_music_and_user_settings_in_place(self):
        self.store.save(CREDENTIALS)
        old_contents = self.file.read_bytes()
        weather = self.config / "fedoratvrc"
        saved_weather = b"[Weather]\ncity=Boston\nunit=C\nlatitude=42.36\n"
        weather.write_bytes(saved_weather)
        spec = importlib.util.spec_from_file_location("update", ROOT / "scripts/fedoratv-update.py")
        updater = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(updater)
        updater.STATE.mkdir(parents=True)
        destination = updater.PATHS["assets/scripts/fedoratv-music.py"]
        destination.parent.mkdir(parents=True)
        destination.write_text("old helper")
        stage = self.home / "stage"
        updated = stage / "assets/scripts/fedoratv-music.py"
        updated.parent.mkdir(parents=True)
        updated.write_text("new helper")
        with patch.object(updater, "command"):
            updater.transaction(stage)
            self.assertEqual(destination.read_text(), "new helper")
            self.assertEqual(music.MusicConfig().load()[0], CREDENTIALS)
            updater.transaction(updater.STATE / "previous", rollback=True)
        self.assertEqual(destination.read_text(), "old helper")
        self.assertEqual(self.file.read_bytes(), old_contents)
        self.assertEqual(weather.read_bytes(), saved_weather)

    def test_staging_and_update_snapshots_reject_misplaced_music_files(self):
        installer = (ROOT / "install.sh").read_text()
        staging = installer.split("check_package_tree() {", 1)[1].split("stage_helpers() {", 1)[0]
        script = """
        set -eu
        die() { printf '%s\n' "$1" >&2; exit 1; }
        STOCK=$1
        SRC=$2
        PKGID=fixture
        TARGET=$3
        """ + "check_package_tree() {" + staging + 'stage_package "$4"\n'
        stock, source, target, output = (self.home / name for name in ("stock", "source", "target", "output"))
        overlay = source / "plasma/plasmoids/fixture"
        for directory in (stock, overlay, target):
            directory.mkdir(parents=True)
        spec = importlib.util.spec_from_file_location("update", ROOT / "scripts/fedoratv-update.py")
        updater = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(updater)
        for directory, name in ((stock, "music.json"), (overlay, ".music-fixture"), (target, "music.json")):
            with self.subTest(directory=directory.name):
                misplaced = directory / name
                misplaced.write_text("dummy-only")
                result = subprocess.run(["bash", "-c", script, "test", stock, source, target, output],
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, 1)
                self.assertIn("Local Music settings", result.stderr)
                self.assertNotIn("dummy-only", result.stdout + result.stderr)
                self.assertFalse(output.exists())
                with self.assertRaisesRegex(RuntimeError, "Local Music settings"):
                    updater.copy(directory, output)
                self.assertTrue(misplaced.exists())
                misplaced.unlink()

    def test_installer_defaults_only_seed_fresh_config(self):
        # Exercise the exact installer block without installing a homescreen into the test user's account.
        installer = (ROOT / "install.sh").read_text()
        weather = installer.split("# ---------------------------------------------------------------- weather preferences\n")[1]
        weather = weather.split("# ---------------------------------------------------------------- homescreen package")[0]
        setup = """
        set -eu
        CONF=$XDG_CONFIG_HOME
        SRC=$1
        INTERACTIVE=0
        have() { return 1; }
        ask() { printf '%s' "$2"; }
        kwriteconfig6() { exit 3; }
        """
        with patch.dict(os.environ, {"FEDORATV_CITY": "", "FEDORATV_UNIT": ""}):
            subprocess.run(["bash", "-c", setup + weather, "test", str(ROOT)], check=True)
            rc = self.config / "fedoratvrc"
            self.assertEqual(rc.read_bytes(), (ROOT / "config/fedoratvrc").read_bytes())
            self.store.save(CREDENTIALS)
            rc.write_text("[Weather]\ncity=Boston\nunit=C\nlatitude=42.36\n[Home]\nlook=custom\n")
            existing = rc.read_bytes()
            subprocess.run(["bash", "-c", setup + weather, "test", str(ROOT)], check=True)
            self.assertEqual(rc.read_bytes(), existing)
            self.assertEqual(self.store.load()[0], CREDENTIALS)
