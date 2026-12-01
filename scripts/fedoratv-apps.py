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
import sys
from pathlib import Path

HOME = Path.home()
DATA = Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local/share")
DIRS = [
    DATA / "applications",
    DATA / "flatpak/exports/share/applications",
    Path("/var/lib/flatpak/exports/share/applications"),
    Path("/usr/local/share/applications"),
    Path("/usr/share/applications"),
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
            apps[did] = {
                "id": did,
                "path": str(f.resolve()),
                "name": e["Name"],
                "icon": e.get("Icon", ""),
                "categories": [c for c in e.get("Categories", "").split(";") if c],
                "takesUri": any(code in ex for code in ("%u", "%U")),
                "takesUrl": any(code in ex for code in ("%u", "%U", "%f", "%F")),
            }
    json.dump([a for a in apps.values() if a], sys.stdout, ensure_ascii=False)
    return 0


if __name__ == "__main__":
    sys.exit(main())
