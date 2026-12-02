#!/usr/bin/python3 -I
# SPDX-FileCopyrightText: 2026 fedoratv contributors
# SPDX-License-Identifier: MIT
"""Local Flatpak catalog and single-transaction worker for the Store tab."""

import fcntl
import gzip
import json
import os
import re
import secrets
import selectors
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET
from pathlib import Path


FLATHUB_REPO = "https://dl.flathub.org/repo/flathub.flatpakrepo"
APP_ID = re.compile(r"[A-Za-z_][A-Za-z0-9_-]*(?:\.[A-Za-z0-9_-]+){2,}\Z")
APP_REF = re.compile(r"(?:app/)?([A-Za-z0-9_.-]+)/([A-Za-z0-9_-]+)/([A-Za-z0-9_.-]+)\Z")
JOB_ID = re.compile(r"[0-9a-f]{32}\Z")
SCOPES = ("user", "system")
TERMINAL = {"completed", "failed", "cancelled"}
DATA = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
FLATPAK = os.environ.get("FLATPAK_USER_DIR") or DATA / "flatpak"
SYSTEM_FLATPAK = os.environ.get("FLATPAK_SYSTEM_DIR") or "/var/lib/flatpak"
CATALOG = Path(__file__).with_name("fedoratv-store-catalog.json")
ENV = {**os.environ, "LC_ALL": "C.UTF-8", "NO_COLOR": "1"}
ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
PERCENT = re.compile(r"(?<!\d)(\d{1,3})%")


class StoreError(Exception):
    pass


def catalog():
    return {item["id"]: dict({"kind": "flatpak"}, **item)
            for item in json.loads(CATALOG.read_text(encoding="utf-8"))}


def command(action, *args, timeout=24):
    return subprocess.run(["flatpak", action, *args], capture_output=True, stdin=subprocess.DEVNULL,
                          text=True, errors="replace", env=ENV, timeout=timeout, check=False)


def table(output, columns):
    for line in output.splitlines():
        values = line.split("\t")
        # Flatpak omits trailing empty cells in its non-TTY output.
        if len(values) <= columns:
            yield values + [""] * (columns - len(values))


def flathub_scopes():
    active, named = [], []
    for scope in SCOPES:
        result = command("remotes", f"--{scope}", "--show-disabled", "--columns=name,url,options")
        if result.returncode:
            continue
        for name, url, options in table(result.stdout, 3):
            if name != "flathub":
                continue
            named.append(scope)
            if url.rstrip("/") in ("https://dl.flathub.org/repo", "https://flathub.org/repo") and not (
                {"disabled", "no-gpg-verify"} & set(re.split(r"[, ]+", options))
            ):
                active.append(scope)
    return active, named


def installations(scope):
    result = command("list", f"--{scope}", "--app", "--columns=ref,name,description,version,origin")
    if result.returncode:
        if scope == "system" and not Path(SYSTEM_FLATPAK).exists() and "No such file" in result.stderr:
            return []
        raise StoreError(f"Could not read {scope} Flatpak applications.")
    entries = []
    for ref, name, description, version, origin in table(result.stdout, 5):
        match = APP_REF.fullmatch(ref)
        if not match or not APP_ID.fullmatch(match[1]):
            continue
        app_id, arch, branch = match.groups()
        entries.append({"id": app_id, "ref": f"app/{app_id}/{arch}/{branch}", "name": name or app_id,
                        "summary": description, "version": version, "origin": origin, "scope": scope})
    return entries


def updates(scope):
    result = command("remote-ls", f"--{scope}", "--app", "--updates", "--columns=ref")
    if result.returncode:
        raise StoreError(f"Could not check {scope} Flatpak updates. Check the network and retry.")
    return {f"app/{'/'.join(match.groups())}" for line in result.stdout.splitlines()
            if (match := APP_REF.fullmatch(line.strip()))}


def snapshot(check_updates=True):
    data = {"available": bool(shutil.which("flatpak")), "flathub": [], "named": [],
            "catalog": list(catalog().values()), "installed": [], "warnings": []}
    if not data["available"]:
        return data
    data["flathub"], data["named"] = flathub_scopes()
    ids = {item["id"] for item in data["catalog"] if item["kind"] == "flatpak"}
    metadata = {}
    for scope in data["flathub"]:
        metadata.update({key: value for key, value in appstream_entries(scope, ids - metadata.keys()).items()})
    if check_updates and not metadata and "user" in data["flathub"]:
        try:
            command("update", "--user", "--appstream", "flathub", timeout=18)
            metadata = appstream_entries("user", ids)
        except subprocess.TimeoutExpired:
            pass
    for item in data["catalog"]:
        cached = metadata.get(item["id"], {})
        for key in ("artwork", "version"):
            if key in cached:
                item[key] = cached[key]
    for scope in SCOPES:
        try:
            installed = installations(scope)
            data["installed"].extend(installed)
            if check_updates and installed:
                pending = updates(scope)
                for item in installed:
                    item["update"] = item["ref"] in pending
        except (StoreError, subprocess.TimeoutExpired) as err:
            data["warnings"].append(str(err) if isinstance(err, StoreError) else
                                    f"{scope.capitalize()} Flatpak check timed out.")
    return data


def appstream_entries(scope, ids, remote="flathub"):
    if not ids:
        return {}
    if not re.fullmatch(r"[A-Za-z0-9_.-]+", remote) or remote in (".", ".."):
        return {}
    root = Path(FLATPAK if scope == "user" else SYSTEM_FLATPAK) / "appstream" / remote
    results = {}
    for active in sorted(root.glob("*/active")):
        for filename in ("appstream.xml.gz", "appstream.xml"):
            path = active / filename
            if not path.is_file():
                continue
            try:
                opener = gzip.open if path.suffix == ".gz" else open
                with opener(path, "rb") as stream:
                    events = ET.iterparse(stream, events=("start", "end"))
                    _, document = next(events)
                    for event, component in events:
                        if event != "end" or component.tag != "component":
                            continue
                        app_id = component.findtext("id", "").removesuffix(".desktop")
                        if app_id in ids and app_id not in results:
                            results[app_id] = component_metadata(component, active)
                            if len(results) == len(ids):
                                return results
                        document.clear()
            except (ET.ParseError, OSError, StopIteration):
                continue
    return results


def component_metadata(component, active):
    description = component.find("description")
    release = component.find("./releases/release")
    screens = []
    for screenshot in component.findall("./screenshots/screenshot"):
        image = screenshot.find("image[@type='source']")
        if image is None:
            image = screenshot.find("image")
        if image is not None and image.text and image.text.startswith("https://"):
            screens.append(image.text)
    metadata = {
        "summary": component.findtext("summary", ""),
        "description": "\n\n".join(" ".join("".join(node.itertext()).split()) for node in description)
        if description is not None else "",
        "publisher": component.findtext("developer/name") or component.findtext("developer_name") or "",
        "version": release.get("version", "") if release is not None else "",
        "screenshots": screens[:8],
    }
    for icon in component.findall("icon[@type='cached']"):
        if not icon.text or Path(icon.text).name != icon.text:
            continue
        for size in ("128x128", "64x64"):
            path = active / "icons" / size / icon.text
            if path.is_file():
                metadata["artwork"] = path.as_uri()
                break
        if "artwork" in metadata:
            break
    return {key: value for key, value in metadata.items() if value}


def details(app_id, scope="", origin=""):
    if not APP_ID.fullmatch(app_id):
        raise StoreError("Invalid Flatpak application ID.")
    if scope not in SCOPES:
        scopes, _ = flathub_scopes()
        scope = scopes[0] if scopes else ""
    remote = origin or "flathub"
    if not scope or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]*", remote):
        return {}
    data = appstream_entries(scope, {app_id}, remote).get(app_id, {})
    if not data and scope == "user":
        # A lightweight metadata refresh, independent of application updates.
        try:
            command("update", f"--{scope}", "--appstream", remote, timeout=18)
            data = appstream_entries(scope, {app_id}, remote).get(app_id, {})
        except subprocess.TimeoutExpired:
            pass
    try:
        result = command("remote-info", f"--{scope}", remote, app_id, timeout=18)
    except subprocess.TimeoutExpired:
        return data
    if result.returncode == 0:
        for line in result.stdout.splitlines():
            key, separator, value = line.strip().partition(":")
            if separator and key in ("Download", "Version"):
                field = "download" if key == "Download" else "version"
                data[field] = value.strip()
    return data


def setup_flathub(active, named):
    if "user" in active:
        return []
    if "user" in named:
        raise StoreError("A different or disabled user remote is named flathub. Check Flatpak settings.")
    return [["remote-add", "--user", "--if-not-exists", "flathub", FLATHUB_REPO]]


def plan(operation, app_id="", scope="", ref=""):
    if operation == "setup":
        return setup_flathub(*flathub_scopes())
    if operation in ("install", "install-with-setup"):
        item = catalog().get(app_id, {})
        if item.get("kind") != "flatpak" or not APP_ID.fullmatch(app_id):
            raise StoreError("This application is unavailable for Flatpak installation.")
        active, named = flathub_scopes()
        if operation == "install" and "user" not in active:
            raise StoreError("Enable the user Flathub remote first.")
        return setup_flathub(active, named) + [
            ["install", "--user", "--noninteractive", "--assumeyes", "flathub", app_id]
        ]
    if operation == "update-all":
        transactions = []
        for location in SCOPES:
            installed = installations(location)
            pending = updates(location) if installed else set()
            refs = [item["ref"] for item in installed if item["ref"] in pending]
            if refs:
                transactions.append(["update", f"--{location}", "--noninteractive", "--assumeyes", *refs])
        return transactions
    if operation not in ("update", "uninstall") or scope not in SCOPES:
        raise StoreError("Unsupported Flatpak operation.")
    if not any(item["id"] == app_id and item["ref"] == ref for item in installations(scope)):
        raise StoreError("This Flatpak is no longer installed in the selected location.")
    return [[operation, f"--{scope}", "--noninteractive", "--assumeyes", ref]]


def runtime():
    location = os.environ.get("XDG_RUNTIME_DIR")
    path = Path(location) / "fedoratv-store" if location else DATA / "fedoratv/store-runtime"
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    stat = path.stat(follow_symlinks=False)
    if path.is_symlink() or stat.st_uid != os.getuid() or stat.st_mode & 0o077:
        raise StoreError("The Store transaction directory must be private.")
    return path


def job_paths(job_id):
    if not JOB_ID.fullmatch(job_id):
        raise StoreError("Invalid Store transaction ID.")
    root = runtime()
    return root / f"{job_id}.json", root / f"{job_id}.cancel"


def write_job(path, state):
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False, encoding="utf-8") as stream:
        json.dump(state, stream)
    os.replace(stream.name, path)


def read_job(job_id):
    path, _ = job_paths(job_id)
    try:
        return json.loads(path.read_text())
    except FileNotFoundError:
        raise StoreError("This Store transaction is no longer available.") from None


def clean_old_jobs(root):
    deadline = time.time() - 86400
    for path in root.glob("*.*"):
        if JOB_ID.fullmatch(path.stem) and path.suffix in (".json", ".cancel") and path.stat().st_mtime < deadline:
            path.unlink(missing_ok=True)


def run_transaction(args, path, cancel, state):
    state.update(progress=None, message="Preparing Flatpak transaction…")
    write_job(path, state)
    with subprocess.Popen(["flatpak", *args], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, env=ENV, start_new_session=True) as process:
        with selectors.DefaultSelector() as selector:
            selector.register(process.stdout, selectors.EVENT_READ)
            tail = ""
            diagnostic = ""
            deadline = time.monotonic() + 3600
            while True:
                if cancel.exists() or time.monotonic() > deadline:
                    timed_out = not cancel.exists()
                    if process.poll() is None:
                        try:
                            os.killpg(process.pid, signal.SIGTERM)
                        except ProcessLookupError:
                            pass
                        try:
                            process.wait(timeout=5)
                        except subprocess.TimeoutExpired:
                            try:
                                os.killpg(process.pid, signal.SIGKILL)
                            except ProcessLookupError:
                                pass
                    if timed_out:
                        raise StoreError("The Flatpak transaction timed out. Retry from the Store.")
                    return False
                if not selector.select(timeout=0.25):
                    continue
                raw = os.read(process.stdout.fileno(), 32768)
                if not raw:
                    break
                tail += raw.decode(errors="replace")
                lines = re.split(r"[\r\n]", tail)
                tail = lines.pop()[-4096:]
                for line in lines:
                    line = ANSI.sub("", line).strip()
                    if "error:" in line.lower() or "warning:" in line.lower():
                        diagnostic = line[:360]
                    match = PERCENT.search(line)
                    if match:
                        progress = min(100, int(match[1]))
                        if progress != state["progress"]:
                            state.update(progress=progress, message="Applying Flatpak changes…")
                            write_job(path, state)
            if process.wait(timeout=10):
                raise StoreError(diagnostic or ANSI.sub("", tail).strip()[:360] or
                                 "Flatpak could not finish the transaction. Check storage, network and permissions.")
    return True


def worker(job_id, operation, app_id, scope, ref):
    path, cancel = job_paths(job_id)
    state = {"id": job_id, "operation": operation, "appId": app_id, "scope": scope,
             "status": "running", "progress": None, "message": "Preparing Flatpak transaction…"}
    with (path.parent / "transaction.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print(json.dumps({"error": "Another Store transaction is running."}), flush=True)
            return
        clean_old_jobs(path.parent)
        write_job(path, state)
        print(json.dumps(state), flush=True)
        try:
            commands = plan(operation, app_id, scope, ref)
            for args in commands:
                if cancel.exists() or not run_transaction(args, path, cancel, state):
                    state.update(status="cancelled", message="Cancelled. Completed changes are retained.")
                    break
            else:
                state.update(status="completed", progress=100, message="Flatpak operation completed.")
        except (StoreError, OSError, subprocess.TimeoutExpired) as err:
            state.update(status="failed", message=str(err) if isinstance(err, StoreError)
                         else "Flatpak could not finish. Check the network, storage and permissions.")
        finally:
            write_job(path, state)
            cancel.unlink(missing_ok=True)


def start(operation, app_id="", scope="", ref=""):
    job_id = secrets.token_hex(16)
    child = subprocess.Popen(
        [sys.executable, "-I", __file__, "worker", job_id, operation, app_id, scope, ref],
        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        text=True, start_new_session=True,
    )
    with child.stdout:
        output = child.stdout.readline()
    if not output:
        raise StoreError("Could not start the Store transaction.")
    return json.loads(output)


def main(argv):
    action, *args = argv
    if action == "worker":
        worker(*args)
        return
    try:
        if action == "snapshot":
            result = snapshot(check_updates=not args)
        elif action == "details":
            result = details(*args)
        elif action == "start":
            result = start(*args)
        elif action == "poll":
            result = read_job(*args)
        elif action == "cancel":
            result = read_job(*args)
            if result["status"] not in TERMINAL:
                _, cancel = job_paths(*args)
                cancel.touch(mode=0o600)
        else:
            raise StoreError("Unsupported Store request.")
    except (StoreError, OSError, subprocess.TimeoutExpired) as err:
        result = {"error": str(err) if isinstance(err, StoreError) else "The Flatpak request could not be completed."}
    print(json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    main(sys.argv[1:])
