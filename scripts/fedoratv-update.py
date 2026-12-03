#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Per-user main branch updater with a recoverable code-only transaction."""
import datetime
import fcntl
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from urllib.request import Request, urlopen

REPO = "https://github.com/CJNG20u/fedoratv"
API = "https://api.github.com/repos/CJNG20u/fedoratv"
COMMIT = re.compile(r"[0-9a-f]{40}")
PKG = "org.kde.bigscreen.homescreen"
DATA = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
CONF = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
FTV = DATA / "fedoratv"
STATE = FTV / "update"
PATHS = {
    "homescreen": DATA / "plasma/plasmoids" / PKG,
    "assets/uninstall.sh": FTV / "uninstall.sh",
    "assets/plasma-bigscreen-inputhandlerrc.template": FTV / "plasma-bigscreen-inputhandlerrc.template",
    "assets/remote/remote-keytest.sh": FTV / "remote/remote-keytest.sh",
    "assets/remote/90-fedoratv-remote.hwdb": FTV / "remote/90-fedoratv-remote.hwdb",
    "units/fedoratv-feed.service": CONF / "systemd/user/fedoratv-feed.service",
    "units/fedoratv-feed.timer": CONF / "systemd/user/fedoratv-feed.timer",
    "installed": FTV / "installed",
}
TOOLS = ("apps", "appimages", "feed", "history", "music", "search", "store", "update", "youtube")
for script in [*(f"fedoratv-{tool}.py" for tool in TOOLS), "fedoratv-store-catalog.json", "validate.sh"]:
    PATHS[f"assets/scripts/{script}"] = FTV / "scripts" / script


def write(path, content):
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as stream:
        stream.write(content)
    os.replace(stream.name, path)


def read(path):
    try:
        return json.loads(path.read_text())
    except (FileNotFoundError, ValueError):
        return {}


def version():
    try:
        return next((line[8:] for line in PATHS["installed"].read_text().splitlines()
                     if line.startswith("version=")), "")
    except FileNotFoundError:
        return ""


def status():
    info = {"installed": version(), "rollback": (STATE / "previous").is_dir(),
            **read(STATE / "checked.json"), **read(STATE / "status.json")}
    if info.get("busy"):
        with (STATE / "lock").open("a") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                return info
        info.update(busy=False, message="The operation was interrupted. Retry to recover the installation.")
    return info


def phase(message, busy=True):
    write(STATE / "status.json", json.dumps({"message": message, "busy": busy}))


def github(path):
    request = Request(API + path, headers={"Accept": "application/vnd.github+json", "User-Agent": "FedoraTV"})
    with urlopen(request, timeout=15) as response:
        return json.load(response)


def check():
    phase("Checking the official repository…")
    head = github("/commits/main")
    latest = head["sha"]
    if not COMMIT.fullmatch(latest):
        raise RuntimeError("The repository returned an invalid commit.")
    installed = version()
    commits = [head]
    if COMMIT.fullmatch(installed) and installed != latest:
        try:
            commits = list(reversed(github(f"/compare/{installed}...{latest}")["commits"][-20:]))
        except (OSError, ValueError, KeyError):
            pass
    changes = []
    for commit in commits:
        summary = (commit["commit"]["message"].splitlines() or [""])[0]
        changes.append(f'{commit["sha"][:10]}  {summary[:240]}')
    write(STATE / "checked.json", json.dumps({"latest": latest, "changes": changes}))
    phase("Fedora TV is up to date." if latest == installed else "Update available.", False)


def remove(path):
    if path.is_dir() and not path.is_symlink():
        shutil.rmtree(path)
    elif path.exists() or path.is_symlink():
        path.unlink()


def copy(source, destination):
    if source.is_symlink():
        destination.symlink_to(source.readlink())
    elif source.is_dir():
        shutil.copytree(source, destination, symlinks=True, ignore=check_package_entries)
    else:
        shutil.copy2(source, destination)


def check_package_entries(_directory, names):
    if any(name == "music.json" or name.startswith(".music-") for name in names):
        raise RuntimeError("Local Music settings were found in a package tree. Move them to your XDG config directory.")
    return []


def replace(source, destination):
    destination.parent.mkdir(parents=True, exist_ok=True)
    # Stage beside the destination so the rename stays on the same filesystem.
    with tempfile.TemporaryDirectory(dir=destination.parent, prefix=".fedoratv-update-") as tmp:
        staged = Path(tmp) / "new"
        if source.exists() or source.is_symlink():
            copy(source, staged)
        if destination.is_dir() and not destination.is_symlink():
            destination.rename(Path(tmp) / "old")
        if staged.exists() or staged.is_symlink():
            staged.replace(destination)
        else:
            remove(destination)


def snapshot(destination):
    destination.mkdir(mode=0o700)
    for name, path in PATHS.items():
        if path.exists() or path.is_symlink():
            target = destination / name
            target.parent.mkdir(parents=True, exist_ok=True)
            copy(path, target)


def apply(source):
    for name, destination in PATHS.items():
        replace(source / name, destination)
    command(["systemctl", "--user", "daemon-reload"], "Could not reload the user service configuration.", 30)


def command(args, error, timeout, **kwargs):
    # Keep subprocess output out of status files and the systemd journal.
    try:
        return subprocess.run(args, check=True, timeout=timeout, stdin=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL, stdout=subprocess.PIPE, text=True, **kwargs).stdout.strip()
    except (subprocess.SubprocessError, OSError):
        raise RuntimeError(error) from None


def recover():
    journal = STATE / "transaction"
    if journal.is_dir():
        phase("Restoring the previous working installation…")
        apply(journal)
        remove(journal)


def transaction(source, rollback=False):
    journal = STATE / "transaction"
    with tempfile.TemporaryDirectory(dir=STATE) as tmp:
        backup = Path(tmp) / "snapshot"
        snapshot(backup)
        backup.rename(journal)
    try:
        apply(source)
    except (OSError, RuntimeError):
        recover()
        raise
    if rollback:
        remove(journal)
        remove(STATE / "previous")
    else:
        remove(STATE / "previous")
        journal.rename(STATE / "previous")


def install(revision):
    if not COMMIT.fullmatch(revision) or revision != read(STATE / "checked.json").get("latest"):
        raise RuntimeError("Check for updates again before installing.")
    if revision == version():
        raise RuntimeError("This revision is already installed.")
    if not shutil.which("git"):
        raise RuntimeError("Git is required to download the selected commit.")
    phase("Downloading the selected commit…")
    with tempfile.TemporaryDirectory(dir=STATE) as tmp:
        source = Path(tmp) / "source"
        stage = Path(tmp) / "stage"
        stage.mkdir()
        command(["git", "init", "-q", str(source)], "Could not create the staging checkout.", 30)
        command(["git", "-C", str(source), "fetch", "--no-tags", "--depth=1", REPO + ".git", revision],
                "Download failed. Check your connection and try again.", 150)
        checked = command(["git", "-C", str(source), "rev-parse", "FETCH_HEAD"],
                          "Could not verify the downloaded revision.", 30)
        if checked != revision:
            raise RuntimeError("The downloaded revision did not match the selected commit.")
        command(["git", "-c", "core.hooksPath=/dev/null", "-C", str(source), "checkout", "--detach", revision],
                "Could not extract the downloaded revision.", 45)
        phase("Validating the staged QML and installer files…")
        command(["bash", str(source / "install.sh"), "--stage-update", str(stage)],
                "Staging or QML validation failed. Verify Plasma Bigscreen and qmllint are installed.", 120)
        if not all((stage / name).exists() for name in PATHS if name != "installed"):
            raise RuntimeError("The staged installation is missing required files.")
        write(stage / "installed", f"version={revision}\ninstalled={datetime.datetime.now().isoformat()}\nsource={REPO}\n")
        phase("Installing the validated update…")
        transaction(stage)
    phase("Update installed. Restart Plasma to load it.", False)


def run(action, revision=""):
    STATE.mkdir(mode=0o700, parents=True, exist_ok=True)
    if action == "status":
        print(json.dumps(status()))
        return
    with (STATE / "lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        try:
            recover()
            if action == "check":
                check()
            elif action == "install":
                install(revision)
            elif action == "restart":
                command(["systemctl", "--user", "restart", "plasma-plasmashell.service"],
                        "Could not restart Plasma.", 45)
            elif action == "rollback":
                previous = STATE / "previous"
                if not previous.is_dir():
                    raise RuntimeError("No rollback snapshot is available.")
                phase("Rolling back…")
                transaction(previous, rollback=True)
                phase("Rollback completed. Restart Plasma to load it.", False)
        except RuntimeError as error:
            phase(str(error), False)
        except (OSError, ValueError, KeyError, IndexError):
            phase("The operation failed. Check your connection and installation, then try again.", False)


if __name__ == "__main__":
    run(*sys.argv[1:])
