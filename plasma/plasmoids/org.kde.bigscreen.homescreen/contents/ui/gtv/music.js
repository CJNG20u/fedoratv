// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
.pragma library

const pageSize = 20;
const previewSize = 8;
const albums = { recent: "recent", newest: "newest", frequent: "frequent", albums: "alphabeticalByName" };

function request(section, offset, query, selection, byAlbum = false) {
    if (selection) {
        const actions = { album: "getAlbum", artist: "getArtist", playlist: "getPlaylist" };
        return { action: actions[selection.kind], parameters: { id: selection.id } };
    }
    if (section in albums) {
        return { action: "getAlbumList2", parameters: { type: albums[section], size: pageSize, offset } };
    }
    const simple = { artists: "getArtists", favorites: "getStarred2", playlists: "getPlaylists" };
    if (section in simple) {
        return { action: simple[section] };
    }
    if (section === "songs") {
        return { action: "browseSongs", parameters: { offset, byAlbum } };
    }
    return { action: "search3", parameters: { query, songCount: pageSize, songOffset: offset,
        albumCount: pageSize, albumOffset: offset, artistCount: pageSize, artistOffset: offset } };
}

function list(value) {
    return Array.isArray(value) ? value : value && typeof value === "object" ? [value] : [];
}

function collection(payload, key, kind) {
    return list(payload?.[key]).filter(item => item && (typeof item.id === "string" && item.id !== ""
        || typeof item.id === "number")).map(item => {
        const entry = {
            id: String(item.id), kind, name: String(item.title || item.name || ""),
            artist: String(item.artist || ""), album: String(item.album || ""),
            art: String(item.coverArt || (kind === "artist" ? item.id : "")), duration: Number(item.duration) || 0
        };
        if (item.owner) {
            entry.secondary = String(item.owner);
        }
        const count = item.songCount ?? item.albumCount;
        if (Number.isInteger(count)) {
            entry.count = count;
        }
        return entry;
    });
}

function unpack(request, result) {
    let items = [];
    let paginated = false;
    switch (request.action) {
    case "browseSongs":
        return { items: collection(result, "songs", "song"), paginated: Number.isInteger(result.nextOffset),
            nextOffset: result.nextOffset, byAlbum: result.byAlbum === true };
    case "getAlbumList2":
        items = collection(result.albumList2, "album", "album");
        paginated = items.length === pageSize;
        break;
    case "getArtists":
        for (const index of list(result.artists?.index)) {
            items = items.concat(collection(index, "artist", "artist"));
        }
        break;
    case "getStarred2":
        items = collection(result.starred2, "song", "song").concat(
            collection(result.starred2, "album", "album"), collection(result.starred2, "artist", "artist"));
        break;
    case "getPlaylists":
        items = collection(result.playlists, "playlist", "playlist");
        break;
    case "getAlbum":
        items = collection(result.album, "song", "song");
        break;
    case "getPlaylist":
        items = collection(result.playlist, "entry", "song");
        break;
    case "getArtist":
        items = collection(result.artist, "album", "album");
        break;
    case "search3": {
        const lists = [collection(result.searchResult3, "song", "song"),
            collection(result.searchResult3, "album", "album"), collection(result.searchResult3, "artist", "artist")];
        items = lists[0].concat(lists[1], lists[2]);
        paginated = lists.some(list => list.length === pageSize);
        break;
    }
    }
    return { items, paginated };
}

function songQueue(items, rowIndex) {
    const songs = items.filter(item => item.kind === "song");
    const index = items[rowIndex]?.kind === "song"
        ? items.slice(0, rowIndex).filter(item => item.kind === "song").length : -1;
    return { songs, index };
}

function featuredAlbum(shelves) {
    let fallback = null;
    for (const section of ["newest", "recent", "albums", "frequent"]) {
        const albums = shelves[section]?.items || [];
        const featured = albums.find(item => item.kind === "album" && item.art);
        if (featured) {
            return { section, item: featured };
        }
        const first = albums.find(item => item.kind === "album");
        if (!fallback && first) {
            fallback = { section, item: first };
        }
    }
    return fallback;
}

function appendPage(previous, next) {
    const seen = new Set(previous.map(item => item.kind + ":" + item.id));
    return previous.concat(next.filter(item => {
        const key = item.kind + ":" + item.id;
        if (seen.has(key)) {
            return false;
        }
        seen.add(key);
        return true;
    }));
}

function mediaUrl(bridge, generation, route, id, artSize = 480) {
    if (!bridge || !generation || id === undefined || id === null || id === "") {
        return "";
    }
    const size = route === "art" ? "&size=" + artSize : "";
    return bridge + "/" + generation + "/" + route + "?id=" + encodeURIComponent(id) + size;
}

function structuredLyrics(payload) {
    let staticLyrics = null;
    for (const verse of list(payload?.lyricsList?.structuredLyrics)) {
        const offset = Number(verse?.offset) || 0;
        const lines = list(verse?.line).filter(line => typeof line?.value === "string").map(line => ({
            text: line.value,
            start: typeof line.start === "number" && Number.isFinite(line.start) ? line.start - offset : null
        }));
        if (!lines.some(line => line.text.trim())) {
            continue;
        }
        if (lines.every(line => line.start !== null)) {
            lines.sort((a, b) => a.start - b.start);
            return { synced: true, lines };
        }
        staticLyrics = staticLyrics || { synced: false, lines };
    }
    return staticLyrics;
}

function loadLyrics(send, track, done, isCurrent = () => true) {
    send({ action: "getLyricsBySongId", parameters: { id: track.id } }, (error, result) => {
        if (!isCurrent()) {
            return;
        }
        const structured = structuredLyrics(result);
        if (structured) {
            done("", structured);
            return;
        }
        send({ action: "getLyrics", parameters: { artist: track.artist || "", title: track.name } },
            (fallbackError, fallback) => {
                if (!isCurrent()) {
                    return;
                }
                const text = fallback?.lyrics?.value;
                const lyrics = typeof text === "string" && text.trim()
                    ? { synced: false, lines: text.trim().split(/\r?\n/).map(line => ({ text: line })) } : null;
                if (lyrics) {
                    done("", lyrics);
                    return;
                }
                send({ action: "lrclibLyrics", parameters: { title: track.name || "", artist: track.artist || "",
                    album: track.album || "", duration: track.duration || 0 } }, (onlineError, online) => {
                    if (isCurrent()) {
                        done(onlineError, online?.lyrics || null);
                    }
                });
            });
    });
}

function lyricIndex(lyrics, position) {
    if (!lyrics?.synced) {
        return -1;
    }
    let first = 0;
    let end = lyrics.lines.length;
    while (first < end) {
        const middle = Math.floor((first + end) / 2);
        if (lyrics.lines[middle].start <= position) {
            first = middle + 1;
        } else {
            end = middle;
        }
    }
    return first - 1;
}

function shuffleQueue(queue, index, random) {
    const rest = queue.filter((track, i) => i !== index);
    for (let i = rest.length - 1; i > 0; i--) {
        const j = Math.floor(random() * (i + 1));
        [rest[i], rest[j]] = [rest[j], rest[i]];
    }
    return index >= 0 ? [queue[index]].concat(rest) : rest;
}

function nextIndex(index, size, direction, loop, finished) {
    if (size === 0) {
        return -1;
    }
    if (finished && loop === "Track") {
        return index;
    }
    const next = index + direction;
    if (next >= 0 && next < size) {
        return next;
    }
    return loop === "Playlist" ? (next + size) % size : -1;
}
