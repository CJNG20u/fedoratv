// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const ui = path.join(__dirname, "../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui");
const music = vm.runInNewContext(fs.readFileSync(path.join(ui, "gtv/music.js"), "utf8")
    .replace(".pragma library", "") + "\n({ request, unpack, songQueue, mediaUrl, loadLyrics, lyricIndex, shuffleQueue, nextIndex, pageSize, featuredAlbum, appendPage });");
const data = value => JSON.parse(JSON.stringify(value));

test("featured library metadata and pagination retain real albums and distinct media types", () => {
    const recent = { id: "recent", kind: "album", art: "art-recent" };
    const newest = { id: "newest", kind: "album", art: "art-new" };
    const bare = { id: "bare", kind: "album", art: "" };
    assert.deepEqual(data(music.featuredAlbum({ newest: { items: [newest] }, recent: { items: [recent] } })),
        { section: "newest", item: newest });
    assert.deepEqual(data(music.featuredAlbum({ newest: { items: [bare] } })), { section: "newest", item: bare });
    const song = { id: "newest", kind: "song" };
    assert.deepEqual(data(music.appendPage([newest], [newest, song, { ...song }, recent])), [newest, song, recent]);
});

test("library pages request appropriate Subsonic endpoints and offsets", () => {
    const recent = music.request("recent", 20, "");
    assert.deepEqual(data(recent), { action: "getAlbumList2", parameters: { type: "recent", size: 20, offset: 20 } });
    const search = music.request("search", 40, "Title & Artist");
    assert.equal(search.parameters.query, "Title & Artist");
    assert.equal(search.parameters.songOffset, 40);
    assert.deepEqual(data(music.request("artists", 0, "ignored")), { action: "getArtists" });
    const collection = music.unpack(recent, { albumList2: { album: Array.from({ length: music.pageSize },
        (_, index) => ({ id: "album" + index, name: "Title " + index })) } });
    assert.equal(collection.paginated, true);
    assert.equal(collection.items[0].kind, "album");
    assert.equal(music.unpack(recent, {}).items.length, 0);
    const album = music.request("albums", 0, "", { kind: "album", id: "a" });
    assert.equal(music.unpack(album, { album: { song: [{ id: "s", title: "Song" }] } }).items[0].kind, "song");
});

test("queue state preserves current track on shuffle and respects repeat", () => {
    const songs = ["first", "second", "third"];
    assert.deepEqual(data(music.shuffleQueue(songs, 1, () => 0)), ["second", "third", "first"]);
    assert.deepEqual(songs, ["first", "second", "third"]);
    assert.equal(music.nextIndex(2, 3, 1, "None", true), -1);
    assert.equal(music.nextIndex(2, 3, 1, "Playlist", true), 0);
    assert.equal(music.nextIndex(0, 3, -1, "Playlist", false), 2);
    assert.equal(music.nextIndex(1, 3, 1, "Track", true), 1);
    assert.equal(music.nextIndex(1, 3, 1, "Track", false), 2);
});

test("xLab song and playlist responses preserve opaque track IDs and duplicate positions", () => {
    const track = { id: "42", title: "First Track", album: "Album", artist: "Artist",
        coverArt: "42", duration: 227, type: "music", mediaType: "song" };
    const songs = music.request("songs", 5, "", undefined, true);
    assert.deepEqual(data(songs), { action: "browseSongs", parameters: { offset: 5, byAlbum: true } });
    const page = music.unpack(songs, { songs: [track], nextOffset: 10, byAlbum: true });
    assert.deepEqual(data(page), { items: [{ id: "42", kind: "song", name: "First Track", artist: "Artist",
        album: "Album", art: "42", duration: 227 }], paginated: true, nextOffset: 10, byAlbum: true });
    const playlist = music.request("playlists", 0, "", { kind: "playlist", id: "pl-7" });
    assert.deepEqual(data(playlist), { action: "getPlaylist", parameters: { id: "pl-7" } });
    const items = music.unpack(playlist, { playlist: { id: "pl-7", entry: [track, { ...track, id: 37 }, track] } }).items;
    const selection = music.songQueue([{ kind: "album" }, ...items], 3);
    assert.deepEqual(data(selection.songs.map(song => song.id)), ["42", "37", "42"]);
    assert.equal(selection.index, 2);
    assert.equal(music.unpack(playlist, { playlist: { entry: track } }).items[0].id, "42");
    assert.equal(music.unpack(playlist, { playlist: { songCount: 0 } }).items.length, 0);
});

test("artwork and playback only expose an encoded ID and session-scoped bridge route", () => {
    const bridge = "http://127.0.0.1:12345/session";
    assert.equal(music.mediaUrl(bridge, "generation", "stream", "id/&?"),
        bridge + "/generation/stream?id=id%2F%26%3F");
    assert.equal(music.mediaUrl(bridge, "generation", "art", "42"), bridge + "/generation/art?id=42&size=480");
    assert.equal(music.mediaUrl(bridge, "generation", "art", "42", 1600), bridge + "/generation/art?id=42&size=1600");
    assert.equal(music.mediaUrl(bridge, "", "stream", "42"), "");
});

test("song-ID lyrics prefer a timed version and apply the millisecond offset when seeking", () => {
    const calls = [];
    const result = { lyricsList: { structuredLyrics: [
        { synced: false, line: [{ value: "Static alternative" }] },
        { synced: true, offset: -250, line: [{ start: 6000, value: "Second line" }, { start: 1000, value: "First line" }] }
    ] } };
    music.loadLyrics((request, done) => {
        calls.push(data(request));
        done("", result);
    }, { id: "42", artist: "Artist", name: "Track" }, (error, lyrics) => {
        assert.equal(error, "");
        assert.equal(lyrics.synced, true);
        assert.equal(lyrics.lines[0].text, "First line");
        assert.equal(music.lyricIndex(lyrics, 1249), -1);
        assert.equal(music.lyricIndex(lyrics, 1250), 0);
        assert.equal(music.lyricIndex(lyrics, 6250), 1);
        assert.equal(music.lyricIndex(lyrics, 1300), 0);
    });
    assert.deepEqual(calls, [{ action: "getLyricsBySongId", parameters: { id: "42" } }]);
});

test("lyrics fall back to static Subsonic lyrics and handle xLab’s empty responses", () => {
    for (const text of ["Line one\r\nLine two", ""]) {
        const calls = [];
        music.loadLyrics((request, done) => {
            calls.push(data(request));
            done("", request.action === "getLyrics" ? { lyrics: { value: text } }
                : { lyricsList: { structuredLyrics: [] } });
        }, { id: "42", artist: "Artist", name: "Track", album: "Album", duration: 220 }, (error, lyrics) => {
            assert.equal(error, "");
            assert.deepEqual(data(lyrics), text ? { synced: false, lines: [{ text: "Line one" }, { text: "Line two" }] } : null);
            assert.equal(music.lyricIndex(lyrics, 3000), -1);
        });
        assert.deepEqual(calls[1], { action: "getLyrics", parameters: { artist: "Artist", title: "Track" } });
        assert.deepEqual(calls.slice(2), text ? [] : [{
            action: "lrclibLyrics", parameters: { title: "Track", artist: "Artist", album: "Album", duration: 220 }
        }]);
    }
});

test("LRCLIB's response reaches the lyric timeline only for the current track", () => {
    const track = { id: "42", name: "Track", artist: "Artist", album: "Album", duration: 220 };
    const lyrics = { synced: true, lines: [{ start: 1200, text: "First line" }, { start: 3000, text: "Second line" }] };
    const pending = [];
    const received = [];
    let serial = 1;
    const send = (request, done) => pending.push({ request, done });
    music.loadLyrics(send, track, (error, result) => received.push({ error, result }), () => serial === 1);
    pending.shift().done("", {});
    pending.shift().done("", {});
    const staleLRCLib = pending.shift();
    assert.equal(staleLRCLib.request.action, "lrclibLyrics");
    serial = 2;
    staleLRCLib.done("", { lyrics });
    assert.equal(received.length, 0);

    music.loadLyrics(send, { ...track, id: "43" }, (error, result) => received.push({ error, result }), () => serial === 2);
    pending.shift().done("Unsupported", {});
    pending.shift().done("", {});
    pending.shift().done("", { lyrics });
    assert.deepEqual(data(received), [{ error: "", result: lyrics }]);
    assert.equal(music.lyricIndex(received[0].result, 3100), 1);
});
