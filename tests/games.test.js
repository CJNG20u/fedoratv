// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const ui = path.join(__dirname, "../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui");
const games = vm.runInNewContext(fs.readFileSync(path.join(ui, "gtv/games.js"), "utf8")
    .replace(".pragma library", "") + "\n({ isGame, isSteam, library, search, edit, move });");

test("desktop categories and known launcher IDs identify games", () => {
    assert.equal(games.isGame(["Game", "ArcadeGame"], "example.desktop"), true);
    assert.equal(games.isGame(["Emulator"], "example.desktop"), true);
    for (const id of ["com.valvesoftware.Steam", "com.heroicgameslauncher.hgl",
        "net.lutris.Lutris", "com.usebottles.bottles", "org.libretro.RetroArch"]) {
        assert.equal(games.isGame([], id + ".desktop"), true);
    }
    assert.equal(games.isGame(["Utility"], "backup-steam.desktop"), false);
    assert.equal(games.isSteam({ id: "com.valvesoftware.Steam" }), true);
});

test("manual add, hide, re-add, move and search survive serialization", () => {
    const apps = [
        { id: "one", name: "Puzzle Race", game: true },
        { id: "two", name: "Arcade", game: true },
        { id: "three", name: "Terminal" }
    ];
    const ids = (list) => Array.from(list, app => app.id);
    let settings = { pinned: [], hidden: [], order: [] };
    assert.deepEqual(ids(games.library(apps, settings)), ["two", "one"]);
    settings = games.edit(settings, "three", true);
    settings = games.edit(settings, "two", false);
    settings = games.move(settings, games.library(apps, settings), "three", -1);
    settings = JSON.parse(JSON.stringify(settings));
    assert.deepEqual(ids(games.library(apps, settings)), ["three", "one"]);
    assert.deepEqual(ids(games.search(games.library(apps, settings), "  RACE puzzle ")), ["one"]);
    assert.deepEqual(ids(games.library(apps, games.edit(settings, "two", true))), ["three", "one", "two"]);
    assert.equal(apps.length, 3);
});
