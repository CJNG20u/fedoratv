#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Read the versioned, profile-scoped xFlowLab launcher export."""
import json
import math
import os
from pathlib import Path
import re

DATA = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
EXPORT = DATA / "xflowlab/fedoratv-playback-v1.json"
TITLE = re.compile(r"(movie|series)/(tt[0-9]+|tmdb/[1-9][0-9]*)")
PROFILE = re.compile(r"[A-Za-z0-9_-]{1,64}")
EPISODE = re.compile(r"([0-9]+):([1-9][0-9]*)")


def history(payload):
    profile = payload.get("profile")
    if payload.get("version") != 1 or not isinstance(profile, str) or not PROFILE.fullmatch(profile):
        return []
    result = {}
    seen = {}
    for row in payload.get("items", []):
        if not isinstance(row, dict):
            continue
        title = TITLE.fullmatch(str(row.get("titlePath", "")))
        episode = EPISODE.fullmatch(str(row.get("episode", "")))
        if not title or (title[1] == "series") != bool(episode) or not isinstance(row.get("title"), str) or not row["title"].strip():
            continue
        updated = row.get("updated")
        if type(updated) not in (int, float) or not 0 < updated < math.inf:
            continue
        path = title[0] + ("/" + episode[0] if episode else "")
        key = json.dumps([profile, path], separators=(",", ":"))
        if seen.get(key, 0) >= updated:
            continue
        seen[key] = updated
        result.pop(key, None)
        position, duration = row.get("position"), row.get("duration")
        if not all(type(n) in (int, float) and 0 < n < math.inf for n in (position, duration)):
            continue
        if row.get("watched") or position >= duration:
            continue
        item = {name: row[name] for name in ("title", "year", "card", "backdrop", "logo", "synopsis")
                if isinstance(row.get(name), str)}
        result[key] = {**item, "id": key, "kind": "continue", "updated": updated,
                       "episode": f"S{episode[1]} E{episode[2]}" if episode else "",
                       "progress": position / duration, "remaining": math.ceil((duration - position) / 60),
                       "resume": f"xflowlab://playback/v1/resume/{profile}/{path}",
                       "restart": f"xflowlab://playback/v1/restart/{profile}/{path}"}
    return sorted(result.values(), key=lambda item: item["updated"], reverse=True)


if __name__ == "__main__":
    try:
        with EXPORT.open() as stream:
            print(json.dumps(history(json.load(stream))))
    except (OSError, ValueError, AttributeError, TypeError):
        print("[]")
