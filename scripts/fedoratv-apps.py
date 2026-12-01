#!/usr/bin/python3 -I
# SPDX-FileCopyrightText: 2026 fedoratv contributors
# SPDX-License-Identifier: MIT
"""List launchable desktop applications for the homescreen (stdout only, no files).

Scans the standard application directories in XDG precedence order (user
entries override system ones with the same desktop id):
    ~/.local/share/applications
    ~/.local/share/flatpak/exports/share/applications
    /var/lib/flatpak/exports/share/applications
    /usr/local/share/applications
    /usr/share/applications
Prints one JSON array: [{ id, path, name, icon, categories, takesUri, takesUrl }].
Entries that are hidden (NoDisplay/Hidden) or not Type=Application are skipped.
The homescreen applies the media whitelist (catalog.js) to this list.
"""

import json
import os
import re
import sys
from pathlib import Path

HOME = Path.home()
DATA = Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local/share")
DIRS = [
    DATA / "applications",
    DATA / "flatpak/exports/share/applications",
    Path("/var/lib/flatpak/exports/share/applications"),
    *(Path(base) / "applications" for base in
      (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":")
      if Path(base).is_absolute()),
]


def parse(path):
    entry, in_main = {}, False
    try:
        text = path.read_text(errors="replace")
    except OSError:
        return None
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("["):
            in_main = line == "[Desktop Entry]"
            continue
        if in_main and "=" in line and not line.startswith("#"):
            k, v = line.split("=", 1)
            entry.setdefault(k.strip(), v.strip())
    return entry


def local_artwork(desktop_id):
    override = DATA / "fedoratv/game-art" / f"{desktop_id.removesuffix('.desktop')}.jpg"
    if override.is_file():
        return str(override)
    shortcut = re.fullmatch(r"steam_app_([0-9]+)\.desktop", desktop_id)
    if shortcut:
        app_id = shortcut[1]
        for steam in (DATA / "Steam", HOME / ".var/app/com.valvesoftware.Steam/.local/share/Steam"):
            cache = steam / "appcache/librarycache"
            for image in (cache / app_id / "header.jpg", cache / f"{app_id}_header.jpg"):
                if image.is_file():
                    return str(image)
    return ""


def main():
    apps = {}
    for d in DIRS:
        if not d.is_dir():
            continue
        for f in sorted(d.rglob("*.desktop")):
            did = str(f.relative_to(d)).replace("/", "-")   # XDG desktop id
            if did in apps:
                continue                                    # overridden by a higher-priority dir
            e = parse(f)
            if not e:
                continue
            apps[did] = None                                # also masks lower dirs when hidden
            if e.get("Type") != "Application" or e.get("NoDisplay") == "true" or e.get("Hidden") == "true":
                continue
            if not e.get("Name") or not e.get("Exec"):
                continue
            ex = e.get("Exec", "")
            categories = [c for c in e.get("Categories", "").split(";") if c]
            if re.search(r"(?:heroic://launch/|lutris:(?://)?(?:rungame|rungameid)/)", ex):
                categories.append("Game")
            apps[did] = {
                "id": did,
                "path": str(f.resolve()),
                "name": e["Name"],
                "icon": e.get("Icon", ""),
                "artwork": local_artwork(did),
                "categories": categories,
                "takesUri": any(code in ex for code in ("%u", "%U")),
                "takesUrl": any(code in ex for code in ("%u", "%U", "%f", "%F")),
            }
    json.dump([a for a in apps.values() if a], sys.stdout, ensure_ascii=False)
    return 0


if __name__ == "__main__":
    sys.exit(main())
