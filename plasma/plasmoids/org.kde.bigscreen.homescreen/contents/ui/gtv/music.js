// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
.pragma library

const pageSize = 20;
const albums = { recent: "recent", newest: "newest", frequent: "frequent", albums: "alphabeticalByName" };

function request(section, offset, query, selection) {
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
    const songs = section === "songs";
    return { action: "search3", parameters: { query: songs ? "" : query, songCount: pageSize, songOffset: offset,
        albumCount: songs ? 0 : pageSize, albumOffset: offset, artistCount: songs ? 0 : pageSize, artistOffset: offset } };
}

function collection(payload, key, kind) {
    return (Array.isArray(payload?.[key]) ? payload[key] : []).filter(item => item.id).map(item => ({
        id: String(item.id), kind, name: String(item.title || item.name || ""),
        artist: String(item.artist || ""), album: String(item.album || ""),
        art: String(item.coverArt || (kind === "artist" ? item.id : "")), duration: Number(item.duration) || 0
    }));
}

function unpack(request, result) {
    let items = [];
    let paginated = false;
    switch (request.action) {
    case "getAlbumList2":
        items = collection(result.albumList2, "album", "album");
        paginated = items.length === pageSize;
        break;
    case "getArtists":
        items = (result.artists?.index || []).flatMap(index => collection(index, "artist", "artist"));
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
        items = lists.flat();
        paginated = lists.some(list => list.length === pageSize);
        break;
    }
    }
    return { items, paginated };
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
