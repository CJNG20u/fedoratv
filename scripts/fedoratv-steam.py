#!/usr/bin/python3 -I
# SPDX-FileCopyrightText: 2026 fedoratv contributors
# SPDX-License-Identifier: MIT
"""Steam dashboard worker. Steam's files are read-only inputs."""
import concurrent.futures
import hashlib
import html
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time
from html.parser import HTMLParser
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode, urlsplit
from urllib.request import Request, urlopen

HOME = Path.home()
DATA = Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local/share")
CACHE = Path(os.environ.get("XDG_CACHE_HOME") or HOME / ".cache") / "fedoratv/steam"
CONFIG = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config") / "fedoratv/steam.json"
FLATPAK = "com.valvesoftware.Steam"
API = "https://api.steampowered.com"
STORE = "https://store.steampowered.com"
CDN = "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps"
LIMIT = 8 * 1024 * 1024
TOKEN = re.compile(r'\s+|//[^\n]*|"(?:\\.|[^"\\])*"|[{}]|[^\s"{}]+')
ASSETS = {
    "backdrop": ("library_hero_2x.jpg", "library_hero.jpg", "library_hero.png"),
    "logo": ("logo_2x.png", "logo.png"),
    "card": ("header.jpg",),
    "portrait": ("library_600x900.jpg",),
}


def parse_vdf(text):
    def tokenize():
        position = 0
        while position < len(text):
            token = TOKEN.match(text, position)
            if token is None:
                raise ValueError("Invalid VDF token")
            position = token.end()
            if not token[0].isspace() and not token[0].startswith("//"):
                yield token[0]

    tokens = tokenize()

    def value(token):
        if token.startswith('"'):
            return re.sub(r'\\([\\"])', r'\1', token[1:-1])
        return token

    def section(depth):
        if depth > 32:
            raise ValueError("VDF too deeply nested")
        result = {}
        for key in tokens:
            if key == "}" and depth:
                return result
            if key in ("{", "}"):
                raise ValueError("Invalid VDF key")
            item = next(tokens, None)
            if item in (None, "}"):
                raise ValueError("Missing VDF value")
            result[value(key).lower()] = section(depth + 1) if item == "{" else value(item)
        if depth:
            raise ValueError("Unclosed VDF section")
        return result

    return section(0)


def read_vdf(path):
    try:
        with path.open(encoding="utf-8-sig", errors="replace") as stream:
            content = stream.read(LIMIT + 1)
        return parse_vdf(content) if len(content) <= LIMIT else {}
    except (OSError, ValueError):
        return {}


def installations(home=HOME, data=DATA):
    native = shutil.which("steam")
    flatpak = shutil.which("flatpak")
    flatpak_installed = False
    if flatpak:
        try:
            flatpak_installed = subprocess.run(
                [flatpak, "info", FLATPAK], stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL, timeout=4, check=False,
            ).returncode == 0
        except (OSError, subprocess.TimeoutExpired):
            pass
    return [
        (kind, command, list(dict.fromkeys(path.resolve() for path in paths if path.is_dir())))
        for kind, command, paths in (
            ("native", [native] if native else [], (
                data / "Steam", home / ".steam/steam", home / ".steam/root",
            )),
            ("flatpak", [flatpak, "run", FLATPAK] if flatpak_installed else [], (
                home / f".var/app/{FLATPAK}/.local/share/Steam",
                home / f".var/app/{FLATPAK}/.steam/steam",
            )),
        )
    ]


def library_dirs(root):
    libraries = {root}
    for file in (root / "steamapps/libraryfolders.vdf", root / "config/libraryfolders.vdf"):
        entries = read_vdf(file).get("libraryfolders", {})
        if isinstance(entries, dict):
            for key, entry in entries.items():
                path = entry.get("path") if isinstance(entry, dict) else entry
                if key.isdecimal() and isinstance(path, str) and Path(path).is_absolute():
                    libraries.add(Path(path))
    return sorted(libraries)


def active_user(root):
    users = read_vdf(root / "config/loginusers.vdf").get("users", {})
    if not isinstance(users, dict):
        return ""
    recent = [key for key, value in users.items() if valid_user(key)
              and isinstance(value, dict) and value.get("mostrecent") == "1"]
    return recent[0] if len(recent) == 1 else ""


def play_times(root, user):
    if not user:
        return {}
    account_id = int(user) & 0xffffffff
    data = read_vdf(root / f"userdata/{account_id}/config/localconfig.vdf")
    for key in ("userlocalconfigstore", "software", "valve", "steam", "apps"):
        data = data.get(key) if isinstance(data, dict) else None
    if not isinstance(data, dict):
        return {}
    return {key: number(entry.get("lastplayed")) for key, entry in data.items()
            if valid_app(key) and isinstance(entry, dict)}


def valid_user(value):
    return isinstance(value, str) and bool(re.fullmatch(r"[0-9]{17}", value))


def valid_app(value):
    return isinstance(value, (str, int)) and bool(re.fullmatch(r"[1-9][0-9]{0,9}", str(value)))


def number(value):
    return int(value) if isinstance(value, (str, int)) and re.fullmatch(r"[0-9]{1,15}", str(value)) else 0


def local_art(root, appid):
    directory = root / "appcache/librarycache"
    art = {}
    for key, names in ASSETS.items():
        for name in names:
            candidates = [directory / f"{appid}_{name}", directory / appid / name]
            candidates.extend(sorted((directory / appid).glob(f"*/{name}")))
            image = next((path for path in candidates if path.is_file()), None)
            if image:
                art[key] = image.as_uri()
                break
    return art


def local(clients):
    games, accounts = {}, set()
    for kind, command, roots in clients:
        for root in roots:
            user = active_user(root)
            played = play_times(root, user)
            if command and user:
                accounts.add(user)
            for library in library_dirs(root):
                for manifest in sorted((library / "steamapps").glob("appmanifest_*.acf")):
                    state = read_vdf(manifest).get("appstate")
                    if not isinstance(state, dict):
                        continue
                    appid = state.get("appid")
                    if (not valid_app(appid) or manifest.name != f"appmanifest_{appid}.acf"
                            or not isinstance(state.get("name"), str) or not state["name"]
                            or not isinstance(state.get("installdir"), str)
                            or state["installdir"] in ("", ".", "..")
                            or Path(state["installdir"]).name != state["installdir"]
                            or not number(state.get("stateflags")) & 4
                            or not (manifest.parent / "common" / state["installdir"]).is_dir()):
                        continue
                    game = {"appid": appid, "name": state["name"], "installed": True,
                            "client": kind if command else "",
                            "lastPlayed": played.get(appid, number(state.get("lastplayed"))
                                                     if user and state.get("lastowner") == user else 0)}
                    game.update(disk_art(appid) | local_art(root, appid))
                    existing = games.get(appid)
                    if not existing or (not existing["client"] and command):
                        games[appid] = game
    return {"games": list(games.values()), "clients": [kind for kind, argv, _ in clients if argv],
            "account": next(iter(accounts)) if len(accounts) == 1 else "",
            "configured": bool(credentials().get("key"))}


def launch(clients, action, appid="", preferred=""):
    commands = {kind: argv for kind, argv, _ in clients if argv}
    command = commands.get(preferred) if preferred else next(iter(commands.values()), None)
    if not command:
        return False
    if action == "bigpicture":
        argument = "-bigpicture"
    elif action in ("play", "install") and valid_app(appid):
        argument = f"steam://{'rungameid' if action == 'play' else 'install'}/{appid}"
    else:
        return False
    subprocess.Popen(command + [argument], start_new_session=True, stdout=subprocess.DEVNULL,
                     stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL)
    return True


def read_json(path):
    try:
        with path.open("rb") as stream:
            data = json.loads(stream.read(LIMIT + 1))
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def atomic(path, data):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    fd, temp = tempfile.mkstemp(prefix="tmp-", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(data)
        os.replace(temp, path)
    finally:
        Path(temp).unlink(missing_ok=True)


def fetch(url, query=None, image=False):
    url += "?" + urlencode(query) if query else ""
    request = Request(url, headers={"User-Agent": "FedoraTV/Steam"})
    with urlopen(request, timeout=5) as response:
        if image and response.headers.get_content_type() not in ("image/jpeg", "image/png"):
            raise ValueError("Unsupported artwork")
        data = response.read(LIMIT + 1)
        if len(data) > LIMIT:
            raise ValueError("Steam response too large")
        return data if image else json.loads(data)


def cached(name, age, load):
    path = CACHE / (name + ".json")
    old = read_json(path)
    try:
        if old and time.time() - path.stat().st_mtime < age:
            return old
        result = load()
        atomic(path, json.dumps(result).encode())
        return result
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return old


def region():
    country = re.search(r"[_-]([A-Z]{2})(?:[.@]|$)",
                        os.getenv("LC_ALL") or os.getenv("LC_MONETARY") or os.getenv("LANG", ""))
    return country[1].lower() if country else ""


def clean(text):
    return html.unescape(re.sub(r"<[^>]*>", " ", text)).strip() if isinstance(text, str) else ""


def steam_art_url(url, appid):
    if not isinstance(url, str):
        return ""
    try:
        parsed = urlsplit(url)
    except ValueError:
        return ""
    if (parsed.scheme == "https" and parsed.netloc in {
            "shared.akamai.steamstatic.com", "shared.fastly.steamstatic.com",
            "cdn.akamai.steamstatic.com", "cdn.cloudflare.steamstatic.com",
    } and f"/apps/{appid}/" in parsed.path):
        return url
    return ""


class CatalogResults(HTMLParser):
    """Read individual game results from Steam's category-filtered search."""
    def __init__(self):
        super().__init__()
        self.games = {}
        self.game = None
        self.title = None

    def handle_starttag(self, tag, attributes):
        attrs = dict(attributes)
        classes = (attrs.get("class") or "").split()
        if tag == "a":
            self.game = None
            self.title = None
            appid = attrs.get("data-ds-appid")
            if ("search_result_row" in classes and valid_app(appid)
                    and (attrs.get("href") or "").startswith(f"{STORE}/app/{appid}/")):
                self.game = {"appid": appid, "free": False}
        elif self.game is not None:
            if tag == "span" and "title" in classes:
                self.title = []
            elif "discount_final_price" in classes and "free" in classes:
                self.game["free"] = True
            elif tag == "img":
                card = steam_art_url(attrs.get("src"), self.game["appid"])
                if card:
                    self.game["card"] = card

    def handle_data(self, data):
        if self.title is not None:
            self.title.append(data)

    def handle_endtag(self, tag):
        if tag == "span" and self.title is not None:
            self.game["name"] = "".join(self.title).strip()
            self.title = None
        elif tag == "a" and self.game is not None:
            if self.game.get("name") and len(self.games) < 30:
                self.games.setdefault(self.game["appid"], self.game)
            self.game = None
            self.title = None


def catalog_search(term):
    # Steam Store category 998 limits search to games.
    query = {"term": term, "category1": 998, "count": 30, "infinite": 1}
    if country := region():
        query["cc"] = country
    payload = fetch(STORE + "/search/results/", query)
    if (not isinstance(payload, dict) or not payload.get("success")
            or not isinstance(payload.get("results_html"), str)):
        raise ValueError("Invalid Steam catalog response")
    parser = CatalogResults()
    parser.feed(payload["results_html"])
    parser.close()
    if payload.get("total_count") and "search_result_row" not in payload["results_html"]:
        raise ValueError("Missing Steam catalog results")
    return list(parser.games.values())


def store_rows():
    country = region()
    payload = fetch(STORE + "/api/featuredcategories", {"cc": country} if country else None)
    result = {}
    for key in ("top_sellers", "specials", "new_releases"):
        section = payload.get(key)
        items = section.get("items") if isinstance(section, dict) else None
        if not isinstance(items, list):
            continue
        row = {}
        for item in items[:40]:
            if (not isinstance(item, dict) or not valid_app(item.get("id"))
                    or not isinstance(item.get("name"), str) or not item["name"].strip()
                    or item.get("type") != 0 or item["id"] in (4165890, 4165900, 4165910)):
                continue
            appid = str(item["id"])
            card = steam_art_url(item.get("large_capsule_image"), appid) or steam_art_url(item.get("header_image"), appid)
            row[appid] = {"appid": appid, "name": item["name"]}
            if card:
                row[appid]["card"] = card
        result[key] = list(row.values())
    if not result:
        raise ValueError("No featured categories")
    return result


def popular(known):
    ranks = fetch(API + "/ISteamChartsService/GetMostPlayedGames/v1/")["response"]["ranks"]
    ids = list(dict.fromkeys(str(item["appid"]) for item in ranks[:25]
                             if isinstance(item, dict) and valid_app(item.get("appid"))))
    unresolved = [appid for appid in ids if appid not in known][:12]
    with concurrent.futures.ThreadPoolExecutor(max_workers=6) as lookup:
        for appid, metadata in zip(unresolved, lookup.map(details, unresolved)):
            if metadata.get("type") == "game":
                known[appid] = {"appid": appid, "name": metadata["name"],
                                "card": metadata.get("header", "")}
    if not any(appid in known for appid in ids):
        raise ValueError("No Steam chart games with names")
    return {"popular": [known[appid] for appid in ids if appid in known]}


def read_public_rows(path):
    return {key: [item for item in row if isinstance(item, dict) and valid_app(item.get("appid"))
                  and isinstance(item.get("name"), str) and item["name"].strip()]
            for key, row in read_json(path).items()
            if key in ("popular", "top_sellers", "specials", "new_releases") and isinstance(row, list)}


def public_source(path, load, mode, previous=None):
    old = read_public_rows(path) or previous or {}
    if mode == "cache":
        return old, ""
    try:
        if mode != "refresh" and old and time.time() - path.stat().st_mtime < 6 * 3600:
            return old, ""
    except OSError:
        pass
    try:
        fresh = load()
    except HTTPError as error:
        return old, f"http-{error.code}"
    except (URLError, OSError):
        return old, "network"
    except (ValueError, KeyError, TypeError, AttributeError):
        return old, "format"
    current = old | fresh
    try:
        # Preserve the old cache's age when Steam returned a partial response.
        if len(fresh) == len(current):
            atomic(path, json.dumps(current).encode())
    except OSError:
        return current, "cache"
    return current, "partial" if set(current) != set(fresh) else ""


def public(mode=""):
    country = region() or "default"
    name = f"store-{country}.json"
    store_path, chart_path = CACHE / f"public-{name}", CACHE / f"charts-{country}.json"
    old_store = read_public_rows(CACHE / name)
    # The chart can use names from the previous store cache while the new one loads.
    known = {item["appid"]: item for row in (read_public_rows(store_path) or old_store).values() for item in row}
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        store = pool.submit(public_source, store_path, store_rows, mode, old_store)
        charts = pool.submit(public_source, chart_path, lambda: popular(known), mode)
        stores, store_issue = store.result()
        ranks, chart_issue = charts.result()
    rows = stores | ranks
    for row in rows.values():
        for item in row:
            item.update(disk_art(item["appid"]))
    issues = {source: issue for source, issue in (("store", store_issue), ("charts", chart_issue)) if issue}
    if mode != "cache" and not all(key in rows for key in ("top_sellers", "specials", "new_releases")):
        issues.setdefault("store", "partial")
    prune()
    return {"rows": rows, "issues": issues}


def details(appid):
    country = region()

    def load():
        query = {"appids": appid}
        if country:
            query["cc"] = country
        entry = fetch(STORE + "/api/appdetails", query)[appid]
        if not entry["success"]:
            return {"unavailable": True}
        value = entry["data"]
        price = value.get("price_overview") or {}
        result = {"name": value["name"], "type": value.get("type"), "description": clean(value.get("short_description")),
                  "genre": ", ".join(item["description"] for item in value.get("genres", [])),
                  "release": value.get("release_date", {}).get("date", ""),
                  "header": steam_art_url(value.get("header_image"), appid)}
        if country and price.get("currency") and price.get("final_formatted"):
            result["price"] = price["final_formatted"] + " " + price["currency"]
            result["discount"] = number(price.get("discount_percent"))
        return result

    return cached(f"details-{country or 'default'}-{appid}", 24 * 3600, load)


def disk_art(appid):
    result = {}
    for key, names in ASSETS.items():
        for name in names:
            path = CACHE / f"{appid}-{name}"
            if path.is_file():
                result[key] = path.as_uri()
                break
    return result


def cache_art(appid, key, names):
    missing = 0
    for name in names:
        path = CACHE / f"{appid}-{name}"
        if path.is_file():
            try:
                os.utime(path, None)
            except OSError:
                pass
            return path.as_uri()
        miss = path.with_name(path.name + ".missing")
        try:
            if time.time() - miss.stat().st_mtime < 24 * 3600:
                missing += 1
                continue
        except OSError:
            pass
        try:
            atomic(path, fetch(f"{CDN}/{appid}/{name}", image=True))
            return path.as_uri()
        except HTTPError as error:
            if error.code in (403, 404):
                missing += 1
                try:
                    atomic(miss, b"")
                except OSError:
                    pass
        except (OSError, ValueError):
            continue
    if missing == len(names):
        try:
            atomic(CACHE / f"{appid}-{key}.missing", b"")
        except OSError:
            pass
    return ""


def assets(appid, present):
    keys = [key for key in ASSETS if key not in present]
    with concurrent.futures.ThreadPoolExecutor(max_workers=5) as pool:
        metadata = pool.submit(details, appid)
        artwork = {key: pool.submit(cache_art, appid, key, ASSETS[key]) for key in keys}
        result = metadata.result()
        result.update({key: future.result() for key, future in artwork.items() if future.result()})
    if "card" in keys and not result.get("card") and result.get("header"):
        try:
            path = CACHE / f"{appid}-header.jpg"
            atomic(path, fetch(result["header"], image=True))
            result["card"] = path.as_uri()
        except (OSError, ValueError):
            pass
    if any(key not in present and key not in result and (CACHE / f"{appid}-{key}.missing").is_file()
           for key in ("backdrop", "logo")):
        result["missingHero"] = True
    prune()
    return result


def prune():
    try:
        files = [p for p in CACHE.iterdir() if not p.name.startswith("tmp")]
        entries = sorted((p.stat().st_mtime, p.stat().st_size, p) for p in files)
        total = sum(entry[1] for entry in entries)
        remaining = len(entries)
        for _, size, path in entries:
            if total <= 256 * 1024 * 1024 and remaining <= 1500:
                break
            path.unlink(missing_ok=True)
            total -= size
            remaining -= 1
    except OSError:
        pass


def credentials():
    try:
        if CONFIG.stat().st_mode & 0o077:
            return {}
    except OSError:
        return {}
    return read_json(CONFIG)


def account_data(user, key, endpoint):
    payload = fetch(f"{API}/IPlayerService/{endpoint}/v1/", {
        "steamid": user, "key": key, "include_appinfo": 1, "count": 40,
    })["response"]
    if not isinstance(payload, dict) or not any(k in payload for k in ("game_count", "total_count", "games")):
        return {"available": False}
    rows = [{"appid": str(game["appid"]), "name": game.get("name") or ""}
            for game in payload.get("games", []) if valid_app(game.get("appid"))]
    return {"available": True, "games": rows}


def personal(test=False, refresh=False):
    settings = credentials()
    user, key = settings.get("user"), settings.get("key")
    if not valid_user(user) or not isinstance(key, str) or not key:
        return {"status": "unconfigured"}
    result = {}
    for row, endpoint in (("owned", "GetOwnedGames"), ("recent", "GetRecentlyPlayedGames")):
        try:
            data = (account_data(user, key, endpoint) if test else
                    cached(f"account-{user}-{row}", 0 if refresh else 6 * 3600, lambda: account_data(user, key, endpoint)))
            if data.get("available"):
                result[row] = data["games"]
            elif data:
                result.setdefault("status", "private")
        except (OSError, ValueError, KeyError, TypeError, AttributeError):
            pass
    result.setdefault("status", "connected" if "owned" in result else "unavailable")
    return result


def dialog_app():
    from PyQt6.QtWidgets import QApplication
    return QApplication.instance() or QApplication(["Fedora TV"])


def prompt(title, secret=False, initial=""):
    from PyQt6.QtWidgets import QInputDialog, QLineEdit
    app = dialog_app()
    mode = QLineEdit.EchoMode.Password if secret else QLineEdit.EchoMode.Normal
    value, accepted = QInputDialog.getText(None, app.applicationDisplayName(), title, mode, initial)
    return value.strip() if accepted else None


def pick_file(title, filters=""):
    from PyQt6.QtWidgets import QFileDialog
    app = dialog_app()
    return QFileDialog.getOpenFileName(None, title, str(HOME), filters)[0]


def executable(value):
    path = Path(value)
    return path.is_absolute() and path.is_file() and os.access(path, os.X_OK)


def shortcut(path):
    if not executable(path):
        return {}
    name = Path(path).stem
    key = hashlib.sha256(os.fsencode(path)).hexdigest()[:24]
    return {"id": f"manual-{key}", "name": name, "executable": path, "game": True}


def customize(current):
    name = prompt("Display name", initial=current)
    if not name:
        return {}
    path = pick_file("Choose artwork or cancel to keep the current image",
                     "Images (*.jpg *.jpeg *.png *.webp)")
    return {"name": name, **({"artwork": path} if path else {})}


def configure():
    current = credentials()
    user = prompt("Steam ID64", initial=current.get("user") or local(installations())["account"])
    if user is None:
        return {"status": "cancelled"}
    if not valid_user(user):
        return {"status": "invalid"}
    key = prompt("Steam Web API key (leave blank to keep your saved key)", secret=True)
    if key is None:
        return {"status": "cancelled"}
    if key and not re.fullmatch(r"[0-9a-fA-F]{32}", key):
        return {"status": "invalid"}
    atomic(CONFIG, json.dumps({"user": user, "key": key or current.get("key", "")}).encode())
    return {"status": "saved"}


def news(appid):
    def load():
        payload = fetch(API + "/ISteamNews/GetNewsForApp/v2/", {"appid": appid, "count": 5, "maxlength": 280})
        items = payload["appnews"]["newsitems"]
        return {"items": [{"title": clean(item["title"]), "url": item["url"]}
                          for item in items if urlsplit(item.get("url", "")).scheme == "https"]}
    return cached("news-" + appid, 3 * 3600, load)


def main(args):
    action = args[0]
    value = args[1] if len(args) > 1 else ""
    if action == "shortcut":
        return shortcut(pick_file("Choose an executable"))
    if action == "customize":
        return customize(value)
    if action == "exec" and executable(value):
        subprocess.Popen([value], cwd=Path(value).parent, start_new_session=True,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL)
        return {"launched": True}
    if action == "local":
        return local(installations())
    if action == "launch":
        return {"launched": launch(installations(), value, *args[2:])}
    if action == "public":
        return public(value)
    if action == "personal":
        return personal(refresh=value == "refresh")
    if action == "test":
        return {"status": personal(test=True)["status"]}
    if action == "save":
        return configure()
    if action == "clear":
        CONFIG.unlink(missing_ok=True)
        for path in CACHE.glob("account-*.json"):
            path.unlink(missing_ok=True)
        return {"status": "cleared"}
    if action in ("assets", "news") and valid_app(value):
        return assets(value, args[2:]) if action == "assets" else news(value)
    return {"error": True}


if __name__ == "__main__":
    try:
        print(json.dumps(main(sys.argv[1:])))
    except (OSError, ValueError, IndexError, KeyError, TypeError, ImportError, AttributeError):
        # Exceptions from authenticated HTTP requests can contain the request URL.
        print('{"error": true}')
