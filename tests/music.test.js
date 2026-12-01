// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const ui = path.join(__dirname, "../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui");
const music = vm.runInNewContext(fs.readFileSync(path.join(ui, "gtv/music.js"), "utf8")
    .replace(".pragma library", "") + "\n({ request, unpack, shuffleQueue, nextIndex, pageSize });");
const data = value => JSON.parse(JSON.stringify(value));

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
