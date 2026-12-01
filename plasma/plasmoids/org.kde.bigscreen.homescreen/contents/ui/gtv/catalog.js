// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
// Curated media-only catalogue for the Google TV-style homescreen.
//
// Home ("Your apps", hero fallback) and the "Top picks" playback target show
// multimedia apps only: everything on this whitelist first (in this order, with
// these taglines), then any other installed app whose .desktop Categories mark
// it as audio / video / TV (Flatpaks included), alphabetically. Media *tools*
// (editors, recorders, mixers, settings) and web browsers stay in the Apps tab.
//
// An app is recognised whether it comes from a distro .desktop file, a Flatpak
// (exports are on XDG_DATA_DIRS) or an AppImage (integrated into
// ~/.local/share/applications by scripts/fedoratv-appimages.py).
// `match` tokens are compared (lower-case) against the storage id and app name;
// the longest matching token wins, so "xflowlab" / "xcinemalab" never match "xcinema".
//
// Custom hero artwork for apps: ~/.local/share/fedoratv/backdrops/<key>.jpg

.pragma library

// Order = order in "Your apps"
var curated = [
    // xFlowLab (formerly xCinemaLab): io.github.cjng20u.xflowlab
    { key: "xflowlab",     match: ["xflowlab", "xflow-lab", "xflow lab", "xcinemalab", "xcinema-lab", "xcinema lab"],
                                                                                  tag: "STREAMING",    tagline: "Movies and series on demand" },
    { key: "xcinema",      match: ["xcinema"],                                    tag: "STREAMING",    tagline: "Movies and series on demand" },
    { key: "stremio",      match: ["stremio"],                                    tag: "STREAMING",    tagline: "Movies, series and live TV in one place" },
    { key: "nuvio",        match: ["nuvio"],                                      tag: "STREAMING",    tagline: "Stream movies and shows" },
    // xStreamLab (formerly xlab-tv): io.github.cjng20u.xstreamlab
    { key: "xlab-tv",      match: ["xstreamlab", "xstream-lab", "xstream lab", "xlab-tv", "xlabtv", "xlab tv", "xlab.tv"],
                                                                                  tag: "LIVE TV",      tagline: "Live channels and the TV guide" },
    { key: "youtube",      match: ["youtube"],                                    tag: "VIDEO",        tagline: "Videos, music and live streams" },
    { key: "vacuumtube",   match: ["vacuumtube"],                                   tag: "VIDEO",        tagline: "YouTube Leanback on the big screen" },
    { key: "freetube",     match: ["freetube"],                                   tag: "VIDEO",        tagline: "YouTube without the tracking" },
    { key: "plex",         match: ["tv.plex", "plex"],                            tag: "STREAMING",    tagline: "Your media, plus free movies and live TV" },
    { key: "jellyfin",     match: ["jellyfin"],                                   tag: "STREAMING",    tagline: "Stream from your personal media server" },
    { key: "kodi",         match: ["kodi", "xbmc"],                               tag: "MEDIA CENTER", tagline: "Your library, add-ons and live TV" },
    { key: "xlabplayer",   match: ["xlabplayer", "xlab-player", "xlab player"],   tag: "PLAYER",       tagline: "Play local and network media" },
    { key: "navidrome",    match: ["navidrome"],                                  tag: "MUSIC",        tagline: "Your music collection, streamed" },
    { key: "elisa",        match: ["org.kde.elisa", "elisa"],                     tag: "MUSIC",        tagline: "Your music library" },
    { key: "dragonplayer", match: ["dragonplayer", "dragon player"],              tag: "PLAYER",       tagline: "Simple video player" },
    { key: "vlc",          match: ["vlc", "videolan"],                            tag: "PLAYER",       tagline: "Plays almost any video or audio" },
    { key: "mpv",          match: ["io.mpv.mpv", "mpv"],                          tag: "PLAYER",       tagline: "Minimal, high-quality video player" },
    { key: "celluloid",    match: ["celluloid"],                                  tag: "PLAYER",       tagline: "Video player" }
];

// "Top picks" / hero titles open in, and show the badge of, the first
// installed app from this list. No browser fallback.
var players = ["xflowlab", "xcinema", "stremio", "nuvio", "plex", "jellyfin", "kodi", "youtube"];

function titleMetadata(item) {
    const type = item.type === "tv" ? "series" : item.type;
    if (type !== "movie" && type !== "series") {
        return null;
    }
    const imdb = [item.imdbId, item.id].find(id => typeof id === "string" && /^tt[0-9]+$/.test(id));
    const tmdb = item.tmdbId;
    return {
        type: type,
        imdb: imdb || "",
        tmdb: (typeof tmdb === "string" || Number.isSafeInteger(tmdb)) && /^[1-9][0-9]*$/.test(tmdb)
            ? String(tmdb) : ""
    };
}

const titleAdapters = {
    xflowlab: function(app, meta) {
        const id = meta.imdb || (meta.tmdb ? "tmdb/" + meta.tmdb : "");
        return id ? "xflowlab://" + meta.type + "/" + id : "";
    },
    stremio: function(app, meta, item) {
        if (!app.path || app.takesUri === false) {
            return "";
        }
        const cached = item.deeplink || "";
        if (cached.startsWith("stremio:///detail/" + meta.type + "/")
                && /^stremio:\/\/\/detail\/(movie|series)\/[A-Za-z0-9_.:%-]+(?:\/[A-Za-z0-9_.:%-]+)?$/.test(cached)) {
            return cached;
        }
        const id = meta.imdb;
        return id ? "stremio:///detail/" + meta.type + "/" + id + (meta.type === "movie" ? "/" + id : "") : "";
    },
    nuvio: function(app, meta) {
        const id = meta.imdb || (meta.tmdb ? "tmdb:" + meta.tmdb : "");
        return app.path && app.takesUri && id
            ? "nuvio://meta?type=" + meta.type + "&id=" + encodeURIComponent(id) : "";
    }
};

function titleLink(app, item) {
    const meta = titleMetadata(item);
    const adapter = Object.prototype.hasOwnProperty.call(titleAdapters, app.key) ? titleAdapters[app.key] : null;
    return meta && adapter ? adapter(app, meta, item) : "";
}

function preferredPlayer(apps, key) {
    return apps.find(app => app.key === key) || apps[0] || null;
}

// Desktop adapters receive the canonical YouTube watch URL as a URI argument.
var videoDesktopAdapters = ["freetube", "youtube", "vacuumtube"];

function youtubeLink(item) {
    return typeof item.id === "string" && /^[A-Za-z0-9_-]{11}$/.test(item.id)
        ? "https://www.youtube.com/watch?v=" + item.id : "";
}

// Never shown on Home even if a token matches (e.g. a browser named "...YouTube...").
// Compared against the dot-separated segments of the storage id.
var browsers = [
    "firefox", "firefox-esr", "chrome", "google-chrome", "google-chrome-stable", "chromium", "chromium-browser",
    "brave", "brave-browser", "microsoft-edge", "microsoft-edge-stable", "edge", "vivaldi", "vivaldi-stable",
    "librewolf", "floorp", "epiphany", "falkon"
];

// Curated tags shown in the Live tab's first row; the rest go in "Players & music"
var liveTags = ["LIVE TV", "STREAMING", "MEDIA CENTER", "VIDEO"];

function normaliseId(id) {
    var s = String(id || "");
    if (s.indexOf("applications:") === 0) {
        s = s.slice(13);
    }
    return s.slice(-8) === ".desktop" ? s.slice(0, -8) : s;
}

// Index of the curated entry with the longest matching token, or -1
function curatedIndex(storageId, name) {
    var id = normaliseId(storageId).toLowerCase();
    var n = String(name || "").toLowerCase();
    var best = -1;
    var bestLen = 0;
    for (var i = 0; i < curated.length; ++i) {
        var m = curated[i].match;
        for (var j = 0; j < m.length; ++j) {
            if (m[j].length > bestLen && (id.indexOf(m[j]) !== -1 || n.indexOf(m[j]) !== -1)) {
                best = i;
                bestLen = m[j].length;
            }
        }
    }
    return best;
}

function isBrowser(storageId, categories) {
    if ((categories || []).indexOf("WebBrowser") !== -1) {
        return true;
    }
    var parts = normaliseId(storageId).toLowerCase().split(".");
    for (var i = 0; i < parts.length; ++i) {
        if (browsers.indexOf(parts[i]) !== -1) {
            return true;
        }
    }
    return false;
}

// freedesktop.org categories that make an app a media app ...
var mediaCategories = ["AudioVideo", "Video", "Audio", "TV", "Music", "Player"];
// ... unless it is a tool rather than something you watch or listen with.
var toolCategories = ["AudioVideoEditing", "Recorder", "Mixer", "Sequencer", "Midi", "DiscBurning",
                      "Settings", "HardwareSettings", "Development", "Engineering", "Graphics",
                      "Photography", "Scanning", "OCR"];
// Media-category apps that are still tools (audio routing, effects, capture).
var toolNames = ["pavucontrol", "easyeffects", "pulseeffects", "helvum", "qpwgraph", "carla",
                 "obs", "com.obsproject", "kdenlive", "shotcut", "audacity", "ardour", "handbrake",
                 "soundconverter", "kamoso", "cheese", "snapshot", "webcamoid", "guvcview"];

function isMediaApp(storageId, categories) {
    var cats = categories || [];
    var media = false;
    for (var i = 0; i < cats.length; ++i) {
        if (toolCategories.indexOf(cats[i]) !== -1) {
            return false;
        }
        if (mediaCategories.indexOf(cats[i]) !== -1) {
            media = true;
        }
    }
    if (!media) {
        return false;
    }
    var id = normaliseId(storageId).toLowerCase();
    for (var j = 0; j < toolNames.length; ++j) {
        if (id.indexOf(toolNames[j]) !== -1) {
            return false;
        }
    }
    return true;
}

// Tag for an app found by its categories (not on the whitelist).
function categoryTag(categories) {
    var cats = categories || [];
    var has = function (c) { return cats.indexOf(c) !== -1; };
    if (has("TV")) {
        return "LIVE TV";
    }
    if ((has("Audio") || has("Music")) && !has("Video")) {
        return "MUSIC";
    }
    if (has("Player")) {
        return "PLAYER";
    }
    return "VIDEO";
}

function isLive(app) {
    return liveTags.indexOf(app.tag) !== -1;
}

// Annotate an app info object { name, icon, comment, storageId, categories }
// with { id, rank, curated, denied, tag, tagline, key }.
// `curated` = a media app for Home: on the whitelist, or found by its categories
// (rank after the whitelist); `denied` = everything else (browsers, utilities).
function describe(info) {
    var browser = isBrowser(info.storageId, info.categories);
    var idx = browser ? -1 : curatedIndex(info.storageId, info.name);
    var entry = idx >= 0 ? curated[idx] : null;
    var byCategory = !browser && idx < 0 && isMediaApp(info.storageId, info.categories);
    var id = normaliseId(info.storageId);
    var media = idx >= 0 || byCategory;
    return {
        name: info.name,
        icon: info.icon,
        comment: info.comment,
        storageId: info.storageId,
        categories: info.categories,
        id: id,
        rank: idx >= 0 ? idx : (byCategory ? curated.length : -1),
        curated: media,
        denied: !media,
        tag: entry ? entry.tag : (byCategory ? categoryTag(info.categories) : ""),
        tagline: entry ? entry.tagline : (info.comment || ""),
        key: entry ? entry.key : id
    };
}
