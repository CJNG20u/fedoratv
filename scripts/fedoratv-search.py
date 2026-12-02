#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""One independent search provider per invocation."""
import importlib
import json
import re
import signal
import sys
from urllib.parse import quote, urlencode

yt = importlib.import_module("fedoratv-youtube")
feed = importlib.import_module("fedoratv-feed")
steam = importlib.import_module("fedoratv-steam")


def titles(kind, query):
    suffix = quote(query, safe="")
    payload = feed.get_json(f"{feed.CINEMETA}/catalog/{kind}/top/search={suffix}.json", timeout=8)
    return [
        {"kind": "title", "type": kind, "id": meta["id"], "imdbId": meta["id"],
         "title": meta["name"], "resultDetail": str(meta.get("releaseInfo") or ""),
         "card": meta.get("background") or meta.get("poster") or ""}
        for meta in payload.get("metas", [])[:30]
        if re.fullmatch(r"tt[0-9]+", str(meta.get("id"))) and meta.get("name")
    ]


def videos(query):
    version, key = yt.web_client()
    headers = {"User-Agent": yt.UA, "Content-Type": "application/json", "Origin": yt.ORIGIN}
    body = json.dumps({"query": query, "context": {"client": {
        "clientName": "WEB", "clientVersion": version, "hl": "en", "gl": "US"
    }}}).encode()
    params = urlencode({"key": key}) if key else ""
    payload = json.loads(yt.request("POST", "/youtubei/v1/search?" + params, headers, body))
    items = {}
    for node in yt.nodes(payload.get("contents", {})):
        item = yt.renderer_item(node)
        if item:
            video, title, channel, image, duration = item
            if isinstance(video, str) and yt.VIDEO_ID.fullmatch(video) and title:
                items.setdefault(video, {
                    "kind": "video", "id": video, "title": title, "channel": channel,
                    "card": image, "duration": duration, "url": f"https://www.youtube.com/watch?v={video}",
                })
        if len(items) >= 30:
            break
    return list(items.values())


if __name__ == "__main__":
    signal.alarm(13)
    try:
        provider, query = sys.argv[1:]
        if provider not in ("movie", "series", "youtube", "steam"):
            raise ValueError()
        search = {"youtube": videos, "steam": steam.catalog_search}.get(provider)
        print(json.dumps(search(query[:150]) if search else titles(provider, query[:150])))
    except Exception:
        sys.exit(1)
