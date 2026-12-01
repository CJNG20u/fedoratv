#!/usr/bin/python3 -I
# SPDX-FileCopyrightText: 2026 fedoratv contributors
# SPDX-License-Identifier: MIT
"""Live feeds for the Google TV-style Plasma Bigscreen homescreen. No keys, no setup.

Writes a cache the homescreen reads (nothing here is user configuration):
    ~/.cache/fedoratv/feed.json
    ~/.cache/fedoratv/img/*.jpg|png

Sources
  1. Stremio Cinemeta "top" catalogs (movies + series): hero + "Top picks for you".
     Real 1280x720 backgrounds, title logos, posters.
  2. Personal catalogs from addons the user already installed in Stremio / Nuvio /
     xCinema / xFlowLab: their local data folders are searched for addon manifest URLs, and
     each addon's browseable catalogs become rows. Addon URLs are never written to
     the cache or logs (they can contain account tokens).
  3. YouTube recommendations from an optional xLab YT server, or public videos
     from Piped, Invidious and YouTube RSS.

Run by fedoratv-feed.timer (at login and hourly). By hand:  ~/.local/share/fedoratv/scripts/fedoratv-feed.py -v
"""

import concurrent.futures as cf
import hashlib
import io
import json
import os
import re
import subprocess
import sys
import time
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

HOME = Path.home()
CACHE = Path(os.environ.get("XDG_CACHE_HOME") or HOME / ".cache") / "fedoratv"
IMG = CACHE / "img"
FEED = CACHE / "feed.json"
UA = "Mozilla/5.0 (X11; Linux x86_64) fedoratv-feed/2.0"
FONT_BOLD = "/usr/share/fonts/google-noto/NotoSans-Bold.ttf"
VERBOSE = "-v" in sys.argv

HERO_COUNT = 6
PICKS_COUNT = 16
ADDON_ROWS_MAX = 4
ADDON_ITEMS = 15
YT_ITEMS = 14

CINEMETA = "https://v3-cinemeta.strem.io"
PIPED = ["https://api.piped.private.coffee", "https://pipedapi.kavin.rocks", "https://pipedapi.adminforge.de"]
INVIDIOUS_LIST = "https://api.invidious.io/instances.json?sort_by=type,users"
YT_RSS_CHANNELS = [  # verified upload feeds, used only when Piped/Invidious are unreachable
    "UCX6OQ3DkcsbYNE6H8uQQuVA", "UCBJycsmduvYEL83R_U4JriQ", "UCHnyfMqiRRG1u-2MsSQLbXA",
    "UCsXVk37bltHxD1rDPwtNM8Q", "UCLA_DiR1FfKNvjuUpBHmylQ", "UCAuUUnT6oDeKwE6v1NGQxug",
    "UCK8sQmJBp8GCxrOtXWBpyEA",
]
YT_ID = re.compile(r"^[A-Za-z0-9_-]{11}$")

# Where Stremio / Nuvio / xCinema keep their data (native, Flatpak, Electron/WebEngine)
ADDON_APP_GLOBS = [
    ".local/share/stremio", ".local/share/Smart Code ltd", ".stremio-server", ".config/stremio*",
    ".local/share/com.stremio*", ".var/app/com.stremio.Stremio",
    ".config/[Nn]uvio*", ".local/share/[Nn]uvio*", ".var/app/*[Nn]uvio*",
    ".config/[Xx][Cc]inema*", ".local/share/[Xx][Cc]inema*", ".var/app/*[Xx][Cc]inema*",
    ".config/[Xx][Ff]low*", ".local/share/[Xx][Ff]low*", ".var/app/*[Xx][Ff]low*",
]
MANIFEST_RE = re.compile(rb"https?://[A-Za-z0-9._~:/?#\[\]@!$&'()*+,;=%-]{4,400}?/manifest\.json")
SKIP_ADDON_HOSTS = ("v3-cinemeta.strem.io", "cinemeta-catalogs.strem.io", "opensubtitles", "watchhub.strem.io")


def log(*a):
    if VERBOSE:
        print(*a, file=sys.stderr)


# ---------------------------------------------------------------- http
def get(url, timeout=20):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "*/*"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()


def get_json(url, timeout=20):
    return json.loads(get(url, timeout))


# ---------------------------------------------------------------- xLab YT
def xlabyt_base(value):
    value = value.strip()
    if len(value) > 2048 or re.search(r"[\s\\\x00-\x1f\x7f]", value):
        raise ValueError("Invalid xLab YT URL")
    url = urllib.parse.urlsplit(value)
    if (url.scheme not in ("http", "https") or not url.hostname
            or url.username is not None or url.fragment or url.port == 0
            or not re.fullmatch(r"(?:[A-Za-z0-9.-]+|\[[0-9A-Fa-f:]+\])(?::[0-9]+)?", url.netloc)
            or not re.fullmatch(r"(?:tv=[01])?", url.query)):
        raise ValueError("Invalid xLab YT URL")
    return url._replace(path=url.path.rstrip("/"), query="").geturl()


def xlabyt_setting(key, default=""):
    try:
        return subprocess.check_output(
            ["kreadconfig6", "--file", "fedoratvrc", "--group", "YouTube", "--key", key, "--default", default],
            text=True, timeout=3).rstrip("\n")
    except (OSError, subprocess.SubprocessError):
        return default


YOUTUBE_SOURCES = ("automatic", "public", "xlabyt")


def youtube_source():
    source = xlabyt_setting("source", "automatic")
    return source if source in YOUTUBE_SOURCES else "automatic"


def write_xlabyt_setting(key, value):
    subprocess.run(["kwriteconfig6", "--file", "fedoratvrc", "--group", "YouTube",
                    "--key", key, "--", value], check=True, timeout=3)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def xlabyt_browse(base, kind, timeout):
    opener = urllib.request.build_opener(NoRedirect())
    request = urllib.request.Request(xlabyt_base(base) + "/api/browse?" + urllib.parse.urlencode({"kind": kind}),
                                     headers={"User-Agent": UA, "Accept": "application/json"})
    with opener.open(request, timeout=timeout) as response:
        data = json.loads(response.read(1024 * 1024))
    if not isinstance(data, dict) or not isinstance(data.get("items"), list):
        raise ValueError("Unexpected xLab YT response")
    return data


def xlabyt_watch_url(base, video_id):
    if not YT_ID.fullmatch(video_id):
        raise ValueError("Invalid YouTube video ID")
    youtube = "https://www.youtube.com/watch?v=" + video_id
    return xlabyt_base(base) + "/watch?" + urllib.parse.urlencode({"url": youtube, "tv": "1"})


def open_xlabyt(video_id):
    url = xlabyt_watch_url(xlabyt_setting("server"), video_id)
    try:
        desktop = subprocess.check_output(["xdg-settings", "get", "default-web-browser"],
                                          text=True, timeout=3).strip()
    except (OSError, subprocess.SubprocessError):
        desktop = ""
    browser = {
        "chromium.desktop": "chromium",
        "chromium-browser.desktop": "chromium-browser",
        "google-chrome.desktop": "google-chrome",
        "brave-browser.desktop": "brave-browser",
        "microsoft-edge.desktop": "microsoft-edge",
        "vivaldi-stable.desktop": "vivaldi-stable",
    }.get(desktop)
    if browser:
        try:
            subprocess.Popen([browser, "--app=" + url], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            return
        except OSError:
            pass
    subprocess.run(["gio", "open", url], check=True, timeout=5)


def xlabyt_command(args):
    try:
        action = args[0]
        if action == "read":
            print(xlabyt_setting("server"))
        elif action == "read-source":
            print(youtube_source())
        elif action == "save-source" and args[1] in YOUTUBE_SOURCES:
            write_xlabyt_setting("source", args[1])
        elif action == "save":
            value = xlabyt_base(args[1]) if args[1] else ""
            write_xlabyt_setting("server", value)
            print(value)
        elif action == "test":
            xlabyt_browse(args[1], "search", timeout=5)
        elif action == "open":
            open_xlabyt(args[1])
        else:
            return 1
    except (IndexError, ValueError, OSError, subprocess.SubprocessError):
        return 1
    return 0


# ---------------------------------------------------------------- images
def pil():
    from PIL import Image, ImageDraw, ImageFilter, ImageFont
    return Image, ImageDraw, ImageFilter, ImageFont


def cache_name(url, suffix):
    return hashlib.sha1(url.encode()).hexdigest()[:20] + suffix


def fetch_image(url, suffix=".jpg", size=None, mode="RGB"):
    """Download + normalise an image into the cache; returns the path or ''."""
    if not url:
        return ""
    path = IMG / cache_name(url + str(size), suffix)
    if path.exists():
        return str(path)
    Image = pil()[0]
    try:
        img = Image.open(io.BytesIO(get(url))).convert(mode)
    except Exception as ex:
        log(f"image failed ({urllib.parse.urlsplit(url).netloc}): {ex}")
        return ""
    if size and img.size != size:
        img = cover(img, size)
    save(img, path)
    return str(path)


def cover(img, size):
    """Scale + centre-crop to exactly `size`."""
    Image = pil()[0]
    w, h = size
    s = max(w / img.width, h / img.height)
    img = img.resize((max(w, round(img.width * s)), max(h, round(img.height * s))), Image.LANCZOS)
    x, y = (img.width - w) // 2, (img.height - h) // 2
    return img.crop((x, y, x + w, y + h))


def save(img, path):
    tmp = path.with_name(path.name + ".tmp")
    if path.suffix == ".png":
        img.save(tmp, "PNG", optimize=True)
    else:
        img.convert("RGB").save(tmp, "JPEG", quality=86, optimize=True, progressive=True)
    os.replace(tmp, path)


def font(size):
    _, _, _, ImageFont = pil()
    try:
        return ImageFont.truetype(FONT_BOLD, size)
    except OSError:
        return ImageFont.load_default(size)


def shade_bottom(img, strength=215, start=0.35):
    Image = pil()[0]
    w, h = img.size
    col = Image.new("L", (1, h))
    for y in range(h):
        col.putpixel((0, y), int(strength * max(0.0, (y / h - start) / (1 - start)) ** 1.4))
    return Image.composite(Image.new("RGB", img.size, (8, 9, 12)), img, col.resize(img.size))


def draw_title(img, title, size=36, max_lines=2, width=None):
    _, ImageDraw, _, _ = pil()
    d = ImageDraw.Draw(img)
    w, h = (width or img.size[0]), img.size[1]
    f = font(size)
    words, lines, cur = title.split(), [], ""
    for wd in words:
        test = (cur + " " + wd).strip()
        if d.textlength(test, font=f) > w - 56 and cur:
            lines.append(cur)
            cur = wd
        else:
            cur = test
    lines.append(cur)
    lines = lines[:max_lines]
    if len(lines) == max_lines and d.textlength(lines[-1], font=f) > w - 56:
        while lines[-1] and d.textlength(lines[-1] + "…", font=f) > w - 56:
            lines[-1] = lines[-1][:-1]
        lines[-1] += "…"
    y = h - 24 - int(size * 1.22) * len(lines)
    for ln in lines:
        d.text((28, y), ln, font=f, fill=(255, 255, 255))
        y += int(size * 1.22)


def make_card(key, title, background="", logo="", poster=""):
    """16:9 640x360 card: real artwork + title logo (or title text)."""
    path = IMG / cache_name("card|" + key + "|" + background + "|" + logo + "|" + poster, ".jpg")
    if path.exists():
        return str(path)
    Image, _, ImageFilter, _ = pil()
    size = (640, 360)
    if background:
        card = cover(Image.open(background).convert("RGB"), size)
    elif poster:
        # Portrait poster: blurred fill behind, sharp poster on the right
        p = Image.open(poster).convert("RGB")
        card = cover(p, size).filter(ImageFilter.GaussianBlur(24))
        card = Image.blend(card, Image.new("RGB", size, (10, 11, 15)), 0.35)
        ph = size[1] - 40
        pw = round(p.width * ph / p.height)
        card.paste(p.resize((pw, ph), Image.LANCZOS), (size[0] - pw - 24, 20))
    else:
        return ""
    text_w = (size[0] - pw - 24) if (poster and not background) else None
    card = shade_bottom(card)
    placed = False
    if logo:
        try:
            lg = Image.open(logo).convert("RGBA")
            lg.thumbnail((int(size[0] * 0.55), int(size[1] * 0.30)), Image.LANCZOS)
            card.paste(lg, (28, size[1] - lg.height - 24), lg)
            placed = True
        except Exception:
            placed = False
    if not placed:
        draw_title(card, title, 36 if not text_w else 32, 3 if text_w else 2, text_w)
    save(card, path)
    return str(path)


# ---------------------------------------------------------------- Cinemeta
def cinemeta_items():
    lists = {}
    for kind in ("movie", "series"):
        try:
            metas = get_json(f"{CINEMETA}/catalog/{kind}/top.json").get("metas", [])
            lists[kind] = [dict(m, type=m.get("type") or kind) for m in metas]
            log(f"cinemeta {kind}: {len(lists[kind])}")
        except Exception as ex:
            print(f"fedoratv-feed: Cinemeta {kind} failed: {ex}", file=sys.stderr)
            lists[kind] = []
    # Interleave movies and series
    merged, seen = [], set()
    for pair in zip(lists["movie"], lists["series"]):
        for m in pair:
            if m.get("id") not in seen and m.get("background") and m.get("name"):
                seen.add(m["id"])
                merged.append(m)
    for m in lists["movie"][len(lists["series"]):] + lists["series"][len(lists["movie"]):]:
        if m.get("id") not in seen and m.get("background") and m.get("name"):
            merged.append(m)
    return merged[:HERO_COUNT + PICKS_COUNT]


def title_item(m, source, with_hero_art, catalog_type=""):
    kind = m.get("type") or catalog_type
    meta_id = str(m.get("id") or "")
    external_ids = m.get("external_ids")
    if not isinstance(external_ids, dict):
        external_ids = {}
    imdb_id = next((
        str(value) for value in (m.get("imdb_id"), m.get("imdbId"), external_ids.get("imdb_id"), meta_id)
        if re.fullmatch(r"tt[0-9]+", str(value))
    ), "")
    tmdb_ref = re.fullmatch(r"tmdb[:/](?:[a-z]+[:/])?([1-9][0-9]*)", meta_id)
    tmdb_id = next((
        str(value) for value in (m.get("tmdb_id"), m.get("tmdbId"), external_ids.get("tmdb_id"),
                                 tmdb_ref[1] if tmdb_ref else None)
        if re.fullmatch(r"[1-9][0-9]*", str(value))
    ), "")
    bg = fetch_image(m.get("background", ""), ".jpg", (1280, 720)) if m.get("background") else ""
    logo = fetch_image(m.get("logo", ""), ".png", None, "RGBA") if m.get("logo") else ""
    poster = "" if bg else fetch_image(m.get("poster", ""), ".jpg")
    card = make_card(m.get("id", m.get("name", "")), m.get("name", ""), bg, logo, poster)
    if not card:
        return None
    genres = m.get("genres") or []
    return {
        "id": meta_id,
        "type": kind,
        "imdbId": imdb_id,
        "tmdbId": tmdb_id,
        "title": m.get("name", ""),
        "year": str(m.get("releaseInfo") or m.get("year") or ""),
        "category": ("Movie" if kind == "movie" else "Series" if kind == "series" else kind.title())
                    + (" · " + genres[0] if genres else ""),
        "provider": source,
        "label": "Trending",
        "overview": " ".join(str(m.get("description") or "").split()),
        "backdrop": bg if with_hero_art else "",
        "logo": logo if with_hero_art else "",
        "card": card,
        # Opens the title page inside Stremio (only used when Stremio is installed)
        "deeplink": (f"stremio:///detail/{urllib.parse.quote(kind, safe='')}/{urllib.parse.quote(meta_id, safe='')}"
                     if kind and meta_id else ""),
    }


# ---------------------------------------------------------------- local addons
def discover_manifests():
    """Addon manifest URLs found in Stremio / Nuvio / xCinema data folders."""
    roots = []
    for pattern in ADDON_APP_GLOBS:
        roots += [p for p in HOME.glob(pattern) if p.is_dir()]
    found = []
    budget = 300 * 1024 * 1024
    for root in roots:
        log(f"addon scan: {root}")
        for f in root.rglob("*"):
            try:
                if not f.is_file() or f.is_symlink():
                    continue
                size = f.stat().st_size
                if size > 50 * 1024 * 1024 or size > budget or f.suffix.lower() in (".mp4", ".mkv", ".jpg", ".png", ".webp", ".so"):
                    continue
                budget -= size
                data = f.read_bytes()
            except OSError:
                continue
            for blob in (data, data.replace(b"\x00", b"")):   # UTF-16 localStorage values
                for m in MANIFEST_RE.finditer(blob):
                    url = m.group(0).decode("ascii", "ignore")
                    if url not in found and not any(h in url for h in SKIP_ADDON_HOSTS):
                        found.append(url)
            if budget <= 0:
                break
    # Stremio's local streaming server exposes the "Local files" addon
    try:
        get("http://127.0.0.1:11470/local-addon/manifest.json", timeout=2)
        found.append("http://127.0.0.1:11470/local-addon/manifest.json")
        log("Stremio streaming server detected")
    except Exception:
        pass
    log(f"addon manifests found: {len(found)}")
    return found


def addon_rows():
    rows = []
    for murl in discover_manifests():
        if len(rows) >= ADDON_ROWS_MAX:
            break
        host = urllib.parse.urlsplit(murl).netloc
        try:
            man = get_json(murl, timeout=12)
        except Exception as ex:
            log(f"addon {host}: manifest failed: {ex}")
            continue
        base = murl[: -len("/manifest.json")]
        for cat in man.get("catalogs", []) or []:
            extras = cat.get("extra") or []
            if any(e.get("isRequired") for e in extras if isinstance(e, dict)) or cat.get("extraRequired"):
                continue
            ctype, cid = cat.get("type", ""), cat.get("id", "")
            try:
                metas = get_json(f"{base}/catalog/{urllib.parse.quote(ctype)}/{urllib.parse.quote(cid)}.json", timeout=15).get("metas", [])
            except Exception as ex:
                log(f"addon {host}: catalog {cid} failed: {ex}")
                continue
            metas = [m for m in metas if m.get("name") and (m.get("background") or m.get("poster"))][:ADDON_ITEMS]
            if len(metas) < 3:
                continue
            with cf.ThreadPoolExecutor(6) as ex:
                items = [i for i in ex.map(lambda m: title_item(m, man.get("name", "Stremio"), False, ctype), metas) if i]
            title = f"{man.get('name', 'Addon')} · {cat.get('name') or cid}".strip(" ·")
            rows.append({"id": "addon-" + hashlib.sha1((murl + cid).encode()).hexdigest()[:10],
                         "title": title, "kind": "title", "items": items})
            log(f"addon row: {title} ({len(items)})")
            if len(rows) >= ADDON_ROWS_MAX or sum(1 for r in rows if r["title"].startswith(man.get("name", ""))) >= 2:
                break
    return rows


# ---------------------------------------------------------------- YouTube
def yt_thumb(vid):
    """Real 16:9 thumbnail straight from i.ytimg.com (hq720/maxres, else letterboxed hq cropped)."""
    for name in ("maxresdefault", "hq720", "hqdefault"):
        p = fetch_image(f"https://i.ytimg.com/vi/{vid}/{name}.jpg", ".jpg", (1280, 720))
        if p:
            return p
    return ""


def yt_from_piped():
    for base in PIPED:
        try:
            data = get_json(f"{base}/trending?region=US", timeout=12)
            vids = [(v["url"].split("v=")[-1], v.get("title", ""), v.get("uploaderName", ""))
                    for v in data if v.get("type") == "stream" and not v.get("isShort")]
            if vids:
                log(f"youtube: piped {base}")
                return vids
        except Exception as ex:
            log(f"youtube: piped {base} failed: {ex}")
    return []


def yt_from_invidious():
    try:
        instances = get_json(INVIDIOUS_LIST, timeout=12)
    except Exception:
        return []
    for name, info in instances:
        if info.get("type") != "https" or not info.get("api"):
            continue
        try:
            data = get_json(f"https://{name}/api/v1/trending?region=US", timeout=12)
            vids = [(v["videoId"], v.get("title", ""), v.get("author", "")) for v in data if v.get("videoId")]
            if vids:
                log(f"youtube: invidious {name}")
                return vids
        except Exception as ex:
            log(f"youtube: invidious {name} failed: {ex}")
    return []


def yt_from_rss():
    ns = {"a": "http://www.w3.org/2005/Atom", "yt": "http://www.youtube.com/xml/schemas/2015"}
    entries = []
    for ch in YT_RSS_CHANNELS:
        try:
            root = ET.fromstring(get(f"https://www.youtube.com/feeds/videos.xml?channel_id={ch}", timeout=12))
        except Exception:
            continue
        for e in root.findall("a:entry", ns)[:3]:
            vid = e.findtext("yt:videoId", "", ns)
            if "/shorts/" in (e.find("a:link", ns).get("href", "") if e.find("a:link", ns) is not None else ""):
                continue
            entries.append((e.findtext("a:published", "", ns), vid, e.findtext("a:title", "", ns),
                            e.findtext("a:author/a:name", "", ns)))
    entries.sort(reverse=True)
    return [(v, t, a) for _p, v, t, a in entries]


def xlabyt_recommendations(server):
    try:
        data = xlabyt_browse(server, "home", timeout=10)
    except (OSError, ValueError):
        log("youtube: xLab YT recommendations unavailable")
        return []
    return [(entry["id"], entry["title"], str(entry.get("channel") or ""))
            for entry in data["items"]
            if isinstance(entry, dict) and entry.get("kind") in ("video", "short")
            and isinstance(entry.get("id"), str) and YT_ID.fullmatch(entry["id"])
            and isinstance(entry.get("title"), str) and entry["title"].strip()]


def youtube_row():
    if youtube_source() != "public":
        server = xlabyt_setting("server")
        if server:
            row = youtube_cards(xlabyt_recommendations(server), "Recommended on YouTube", "xlabyt")
            if row:
                return row
    vids = yt_from_piped() or yt_from_invidious() or yt_from_rss()
    return youtube_cards(vids, "Trending on YouTube", "public")


def youtube_cards(vids, title, source):
    vids = [v for v in vids if YT_ID.match(v[0] or "")]
    seen, uniq = set(), []
    for v in vids:
        if v[0] not in seen:
            seen.add(v[0])
            uniq.append(v)
    uniq = uniq[:YT_ITEMS]

    def build(v):
        vid, name, channel = v
        thumb = yt_thumb(vid)
        if not thumb:
            return None
        Image = pil()[0]
        # Clean thumbnail (YouTube thumbnails carry their own text); the
        # homescreen shows the video title under the focused card
        path = IMG / cache_name("ytcard|" + vid, ".jpg")
        if not path.exists():
            save(cover(Image.open(thumb).convert("RGB"), (640, 360)), path)
        return {"id": vid, "title": name, "channel": channel, "card": str(path),
                "url": f"https://www.youtube.com/watch?v={vid}"}

    with cf.ThreadPoolExecutor(6) as ex:
        items = [i for i in ex.map(build, uniq) if i]
    log(f"youtube: {len(items)} items ({title})")
    return {"id": "youtube", "title": title, "kind": "video", "source": source, "items": items} if items else None


# ---------------------------------------------------------------- main
def main():
    IMG.mkdir(parents=True, exist_ok=True)
    try:
        previous = json.loads(FEED.read_text())
    except (OSError, ValueError):
        previous = {}

    metas = cinemeta_items()
    with cf.ThreadPoolExecutor(8) as ex:
        titles = list(ex.map(lambda im: title_item(im[1], "Stremio", im[0] < HERO_COUNT), enumerate(metas)))
    titles = [t for t in titles if t]
    hero, picks = titles[:HERO_COUNT], titles[HERO_COUNT:]

    rows = []
    try:
        rows += addon_rows()
    except Exception as ex:
        print(f"fedoratv-feed: addon discovery failed: {ex}", file=sys.stderr)
    yt = None
    try:
        yt = youtube_row()
    except Exception as ex:
        print(f"fedoratv-feed: YouTube failed: {ex}", file=sys.stderr)

    # Keep the last good data for any source that failed this time
    if not hero and previous.get("hero"):
        hero, picks = previous.get("hero", []), previous.get("picks", [])
    if yt is None:
        yt = next((r | {"title": "Trending on YouTube"} for r in previous.get("rows", [])
                   if r.get("id") == "youtube" and r.get("source", "public") == "public"), None)
    if yt:
        rows.insert(0, yt)

    feed = {"updated": int(time.time()), "hero": hero, "picks": picks, "rows": rows}
    tmp = FEED.with_name("feed.json.tmp")
    tmp.write_text(json.dumps(feed, ensure_ascii=False))
    os.replace(tmp, FEED)

    # Prune artwork no longer referenced
    keep = set()
    for it in hero + picks + [i for r in rows for i in r.get("items", [])]:
        for k in ("backdrop", "logo", "card"):
            if it.get(k):
                keep.add(Path(it[k]).name)
    used_sources = {Path(p).name for p in keep}
    for f in IMG.iterdir():
        if f.name not in used_sources and time.time() - f.stat().st_mtime > 3 * 86400:
            f.unlink(missing_ok=True)
    log(f"wrote {FEED}: hero {len(hero)}, picks {len(picks)}, rows {[r['title'] for r in rows]}")
    return 0


if __name__ == "__main__":
    sys.exit(xlabyt_command(sys.argv[2:]) if len(sys.argv) > 2 and sys.argv[1] == "--xlabyt" else main())
