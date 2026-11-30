#!/usr/bin/python3 -I
# SPDX-FileCopyrightText: 2026 fedoratv contributors
# SPDX-License-Identifier: MIT
"""Integrate whitelisted media AppImages so the homescreen can pin them.

Plain AppImages have no .desktop file, so Plasma's app list never sees them.
This scans the usual AppImage folders and writes
~/.local/share/applications/fedoratv-appimage-<key>.desktop for each AppImage whose
file name matches the media whitelist (same keys as plasma/.../contents/ui/gtv/catalog.js).
Generated entries are removed again when their AppImage disappears. AppImages
already integrated by another tool (AppImageLauncher, Gear Lever, ...) are skipped.

Run by fedoratv-feed.service (every 6 h and at login); safe to run by hand:
    ~/.local/share/fedoratv/scripts/fedoratv-appimages.py -v
The AppImage must be executable (chmod +x) to launch.
"""

import os
import shutil
import subprocess
import sys
from pathlib import Path

HOME = Path.home()
DATA = Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local/share")
APPS = DATA / "applications"
SCAN = [HOME / "Applications", HOME / "AppImages", HOME / ".local/bin", HOME / "Downloads",
        HOME / "Desktop", HOME / "bin", Path("/opt")]
PREFIX = "fedoratv-appimage-"
VERBOSE = "-v" in sys.argv

# key -> (match tokens, display name, icon, categories). Keep in sync with catalog.js.
WHITELIST = {
    "xflowlab":     (["xflowlab", "xflow-lab", "xflow_lab", "xcinemalab", "xcinema-lab", "xcinema_lab"], "xFlowLab", "video-x-generic", "AudioVideo;Video;Player;"),
    "xcinema":      (["xcinema"],                 "xCinema",       "video-x-generic",  "AudioVideo;Video;Player;"),
    "stremio":      (["stremio"],                 "Stremio",       "video-x-generic",  "AudioVideo;Video;Player;"),
    "nuvio":        (["nuvio"],                   "Nuvio",         "video-x-generic",  "AudioVideo;Video;Player;"),
    "xlab-tv":      (["xlab-tv", "xlabtv", "xlab_tv"], "xLab TV",  "video-television", "AudioVideo;Video;TV;"),
    "youtube":      (["youtube"],                 "YouTube",       "video-x-generic",  "AudioVideo;Video;"),
    "freetube":     (["freetube"],                "FreeTube",      "video-x-generic",  "AudioVideo;Video;"),
    "plex":         (["plex"],                    "Plex",          "video-x-generic",  "AudioVideo;Video;Player;"),
    "jellyfin":     (["jellyfin"],                "Jellyfin",      "video-x-generic",  "AudioVideo;Video;Player;"),
    "kodi":         (["kodi"],                    "Kodi",          "video-x-generic",  "AudioVideo;Video;Player;TV;"),
    "xlabplayer":   (["xlabplayer", "xlab-player", "xlab_player"], "xLab Player", "video-x-generic", "AudioVideo;Video;Player;"),
    "navidrome":    (["navidrome"],               "Navidrome",     "audio-x-generic",  "AudioVideo;Audio;Music;"),
    "elisa":        (["elisa"],                   "Elisa",         "audio-x-generic",  "AudioVideo;Audio;Music;"),
    "dragonplayer": (["dragonplayer", "dragon-player"], "Dragon Player", "video-x-generic", "AudioVideo;Video;Player;"),
    "vlc":          (["vlc"],                     "VLC",           "vlc",              "AudioVideo;Video;Player;"),
    "mpv":          (["mpv"],                     "mpv",           "mpv",              "AudioVideo;Video;Player;"),
    "celluloid":    (["celluloid"],               "Celluloid",     "video-x-generic",  "AudioVideo;Video;Player;"),
}


def log(*a):
    if VERBOSE:
        print(*a, file=sys.stderr)


def match(name):
    """Whitelist key for an AppImage file name (longest token wins), or None."""
    n = name.lower()
    best, best_len = None, 0
    for key, (tokens, *_rest) in WHITELIST.items():
        for t in tokens:
            if t in n and len(t) > best_len:
                best, best_len = key, len(t)
    return best


def find_appimages():
    found = {}
    for d in SCAN:
        if not d.is_dir():
            continue
        for p in list(d.glob("*")) + list(d.glob("*/*")):
            if p.is_file() and p.suffix.lower() == ".appimage":
                key = match(p.name)
                if key and key not in found:
                    found[key] = p.resolve()
    return found


def already_integrated(path):
    """True if a non-generated .desktop file already launches this AppImage."""
    s = str(path)
    for d in (APPS, HOME / ".local/share/flatpak/exports/share/applications"):
        if d.is_dir():
            for f in d.glob("*.desktop"):
                if f.name.startswith(PREFIX):
                    continue
                try:
                    if s in f.read_text(errors="ignore"):
                        return True
                except OSError:
                    pass
    return False


def desktop_entry(key, path):
    _tokens, name, icon, cats = WHITELIST[key]
    quoted = '"' + str(path).replace("\\", "\\\\").replace('"', '\\"').replace("`", "\\`").replace("$", "\\$") + '"'
    return (
        "[Desktop Entry]\n"
        "Type=Application\n"
        f"Name={name}\n"
        f"Comment={name} (AppImage)\n"
        f"Exec={quoted} %U\n"
        f"TryExec={path}\n"
        f"Icon={icon}\n"
        f"Categories={cats}\n"
        "Terminal=false\n"
        "X-GTV-Generated=true\n"
    )


def main():
    APPS.mkdir(parents=True, exist_ok=True)
    wanted = {}
    for key, path in find_appimages().items():
        if already_integrated(path):
            log(f"{key}: {path} already has a launcher, skipping")
            continue
        wanted[APPS / f"{PREFIX}{key}.desktop"] = desktop_entry(key, path)

    changed = False
    for f, text in wanted.items():
        if not f.exists() or f.read_text() != text:
            f.write_text(text)
            changed = True
            log(f"wrote {f}")
    for f in APPS.glob(f"{PREFIX}*.desktop"):
        if f not in wanted:
            f.unlink()
            changed = True
            log(f"removed stale {f}")

    if changed and shutil.which("kbuildsycoca6"):
        subprocess.run(["kbuildsycoca6"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
    log(f"{len(wanted)} AppImage launcher(s) managed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
