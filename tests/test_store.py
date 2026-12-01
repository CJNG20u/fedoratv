# SPDX-FileCopyrightText: 2026 fedoratv contributors
# SPDX-License-Identifier: MIT
import gzip
import importlib.util
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("store", Path(__file__).parents[1] / "scripts/fedoratv-store.py")
store = importlib.util.module_from_spec(spec)
spec.loader.exec_module(store)
APP = "rocks.shy.VacuumTube"
REF = f"app/{APP}/x86_64/stable"


class StoreTest(unittest.TestCase):
    def test_catalog_sources_and_identifiers(self):
        catalog = store.catalog()
        self.assertIn("org.jellyfin.JellyfinDesktop", catalog)
        self.assertTrue(catalog["com.valvesoftware.Steam"]["community"])
        self.assertEqual(catalog["nuvio"]["kind"], "external")
        self.assertEqual(catalog["xflowlab"]["kind"], "unavailable")
        for key, entry in catalog.items():
            if entry["kind"] == "flatpak":
                self.assertRegex(key, store.APP_ID)
            elif entry["kind"] == "web":
                self.assertTrue(entry["url"].startswith("https://"))

    def test_flatpak_scopes_and_update_detection(self):
        def flatpak(action, *args, **kwargs):
            if action == "remotes":
                output = ("flathub\thttps://dl.flathub.org/repo/\n" if "--user" in args
                          else "flathub\thttps://example.org/repo/\t\n")
            elif action == "list":
                output = f"{REF}\tVacuumTube\tUnofficial Leanback client\t2.1.1\tflathub\n"
            elif action == "remote-ls":
                output = REF + "\n" if "--system" in args else ""
            else:
                self.assertEqual((action, args), ("update", ("--user", "--appstream", "flathub")))
                output = ""
            return subprocess.CompletedProcess(args, 0, stdout=output, stderr="")
        with patch.object(store.shutil, "which", return_value="/usr/bin/flatpak"), patch.object(store, "command", flatpak):
            result = store.snapshot()
            planned = store.plan("update-all")
        self.assertEqual(result["flathub"], ["user"])
        self.assertEqual([item["scope"] for item in result["installed"]], ["user", "system"])
        self.assertEqual([item["update"] for item in result["installed"]], [False, True])
        self.assertEqual(planned, [["update", "--system", "--noninteractive", "--assumeyes", REF]])

    def test_plan_uses_per_user_install_and_targeted_uninstall_without_data_removal(self):
        with patch.object(store, "flathub_scopes", return_value=(["user"], ["user"])):
            self.assertEqual(store.plan("install", APP),
                             [["install", "--user", "--noninteractive", "--assumeyes", "flathub", APP]])
            for bad in ("nuvio", "netflix", "evil;rm", "org.example.Uncurated"):
                with self.assertRaises(store.StoreError):
                    store.plan("install", bad)
        with patch.object(store, "installations", return_value=[{"id": APP, "ref": REF}]):
            self.assertEqual(store.plan("uninstall", APP, "system", REF),
                             [["uninstall", "--system", "--noninteractive", "--assumeyes", REF]])
            with self.assertRaisesRegex(store.StoreError, "no longer installed"):
                store.plan("uninstall", APP, "system", REF + "beta")
        with patch.object(store, "flathub_scopes", return_value=([], [])):
            self.assertEqual(store.plan("setup")[0][-1], store.FLATHUB_REPO)
        with patch.object(store, "flathub_scopes", return_value=([], ["user"])):
            with self.assertRaisesRegex(store.StoreError, "named flathub"):
                store.plan("setup")

    def test_first_install_can_enable_user_flathub_with_consent(self):
        install = ["install", "--user", "--noninteractive", "--assumeyes", "flathub", APP]
        with patch.object(store, "flathub_scopes", return_value=(["system"], ["system"])):
            with self.assertRaisesRegex(store.StoreError, "Enable the user Flathub remote first"):
                store.plan("install", APP)
            self.assertEqual(store.plan("install-with-setup", APP), [
                ["remote-add", "--user", "--if-not-exists", "flathub", store.FLATHUB_REPO],
                install,
            ])
        with patch.object(store, "flathub_scopes", return_value=(["user"], ["user"])):
            self.assertEqual(store.plan("install-with-setup", APP), [install])
        with patch.object(store, "flathub_scopes", return_value=([], ["user"])):
            with self.assertRaisesRegex(store.StoreError, "named flathub"):
                store.plan("install-with-setup", APP)

    def test_appstream_screenshots_developer_and_version(self):
        with tempfile.TemporaryDirectory() as directory:
            active = Path(directory) / "appstream/flathub/x86_64/active"
            active.mkdir(parents=True)
            with gzip.open(active / "appstream.xml.gz", "wt") as stream:
                stream.write(f"""<components><component><id>{APP}</id><summary>Summary</summary>
                  <developer><name>Developer</name></developer>
                  <description><p>Details</p></description><releases><release version="1.2"/></releases>
                  <screenshots><screenshot><image type="source">https://app.test/s.png</image></screenshot>
                  <screenshot><image>http://app.test/s.png</image></screenshot></screenshots>
                  </component></components>""")
            with patch.object(store, "FLATPAK", directory):
                result = store.appstream_entries("user", {APP})[APP]
        self.assertEqual(result, {"summary": "Summary", "description": "Details",
                                 "publisher": "Developer", "version": "1.2",
                                 "screenshots": ["https://app.test/s.png"]})

    def test_worker_terminal_states(self):
        cases = [("completed", True), ("cancelled", False), ("failed", store.StoreError("No space left"))]
        for status, outcome in cases:
            with self.subTest(status=status), tempfile.TemporaryDirectory() as directory:
                job_id = "0" * 32
                callback = {"side_effect" if isinstance(outcome, Exception) else "return_value": outcome}
                with patch.object(store, "runtime", return_value=Path(directory)), patch.object(
                    store, "plan", return_value=[["install", APP]]
                ), patch.object(store, "run_transaction", **callback), patch("builtins.print"):
                    store.worker(job_id, "install", APP, "user", "")
                    job = store.read_job(job_id)
                self.assertEqual(job["status"], status)
                if status == "failed":
                    self.assertEqual(job["message"], "No space left")

    def test_transaction_records_progress_and_failure_without_running_flatpak(self):
        popen = subprocess.Popen
        for output, code in [("Applying 40%\n", 0), ("error: Not enough disk space\n", 1)]:
            with self.subTest(code=code), tempfile.TemporaryDirectory() as directory:
                path = Path(directory) / "job.json"
                cancel = Path(directory) / "cancel"
                state = {}
                program = f"import sys; print({output!r}, end=''); sys.exit({code})"
                with patch.object(store.subprocess, "Popen", side_effect=lambda command, **kwargs:
                                  popen([sys.executable, "-c", program.replace("\\\\n", "\\n")], **kwargs)):
                    if code:
                        with self.assertRaisesRegex(store.StoreError, "Not enough disk space"):
                            store.run_transaction(["install", APP], path, cancel, state)
                    else:
                        self.assertTrue(store.run_transaction(["install", APP], path, cancel, state))
                        self.assertEqual(state["progress"], 40)

    def test_transaction_cancellation_interrupts_only_its_child(self):
        popen = subprocess.Popen
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "job.json"
            cancel = Path(directory) / "cancel"
            cancel.touch()
            with patch.object(store.subprocess, "Popen", side_effect=lambda command, **kwargs:
                              popen([sys.executable, "-c", "import time; time.sleep(5)"], **kwargs)):
                self.assertFalse(store.run_transaction(["install", APP], path, cancel, {}))
