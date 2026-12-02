// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const ui = path.join(__dirname, "../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui");
const games = vm.runInNewContext(fs.readFileSync(path.join(ui, "gtv/games.js"), "utf8")
    .replace(".pragma library", "") + "\n({ isGame, isSteam, library, search, edit, move, normalize, dashboard, artwork, isStreaming });");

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

test("Steam dashboard preserves old pins and hides empty rows and duplicate cards", () => {
    const settings = games.normalize({ pinned: ["utility"], hidden: ["secret"], order: ["utility"],
        favorites: ["steam_app_620"], hiddenRows: ["top_sellers"], rowOrder: ["streaming"] });
    const apps = [
        { id: "utility", name: "Utility" },
        { id: "steam", name: "Steam", game: true },
        { id: "secret", name: "Secret", game: true },
        { id: "minecraft-launcher", name: "Minecraft", game: games.isGame([], "minecraft-launcher") },
        { id: "moonlight-qt", name: "Moonlight", game: games.isGame([], "moonlight-qt") }
    ];
    const game = { appid: "620", name: "Portal 2" };
    const dashboard = games.dashboard(apps, [{ ...game, lastPlayed: 10, installed: true }],
        { owned: [game, game], recent: [game] }, { top_sellers: [game] }, settings);
    assert.deepEqual(Array.from(dashboard.rows, row => row.key),
        ["streaming", "favorites", "recent", "installed", "owned", "other"]);
    assert.deepEqual(Array.from(dashboard.rows.find(row => row.key === "other").items, app => app.name),
        ["Utility", "Minecraft"]);
    assert.equal(dashboard.rows.find(row => row.key === "recent").items.length, 1);
    assert.equal(dashboard.rows.find(row => row.key === "favorites").items[0].installed, true);
    assert.equal(dashboard.all.some(app => app.name === "Steam"), false);
    assert.equal(games.artwork(apps[3], "card"), "");
    assert.match(games.artwork(game, "card"), /\/620\/header\.jpg$/);
});

test("Other Games defaults to last after all public discovery rows", () => {
    const apps = [{ id: "minecraft", name: "Minecraft", game: true }];
    const feeds = Object.fromEntries(["popular", "top_sellers", "specials", "new_releases"]
        .map((key, index) => [key, [{ appid: String(index + 1), name: key }]]));
    const keys = settings => Array.from(games.dashboard(apps, [], {}, feeds, games.normalize(settings)).rows, row => row.key);
    assert.deepEqual(keys({}), ["popular", "top_sellers", "specials", "new_releases", "other"]);
    assert.deepEqual(keys({ rowOrder: ["other"] }), ["other", "popular", "top_sellers", "specials", "new_releases"]);
});
