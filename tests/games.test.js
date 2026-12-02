// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const ui = path.join(__dirname, "../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui");
const games = vm.runInNewContext(fs.readFileSync(path.join(ui, "gtv/games.js"), "utf8")
    .replace(".pragma library", "") + "\n({ isGame, isSteam, library, search, edit, move, normalize, dashboard, artwork, isStreaming, searchResults, steamAction });");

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

test("Steam keeps its default row order and honors custom ordering", () => {
    const apps = [{ id: "minecraft", name: "Minecraft", game: true },
        { id: "moonlight", name: "Moonlight", game: true }];
    const feeds = Object.fromEntries(["popular", "top_sellers", "specials", "new_releases"]
        .map((key, index) => [key, [{ appid: String(index + 1), name: key }]]));
    const local = [{ appid: "90", name: "Installed", installed: true, lastPlayed: 1 }];
    const personal = { owned: [{ appid: "91", name: "Owned" }] };
    const keys = (settings, installed = local) => Array.from(games.dashboard(
        apps, installed, personal, feeds, games.normalize(settings)).rows, row => row.key);
    const defaults = ["recent", "installed", "streaming", "owned", "popular", "top_sellers", "specials", "new_releases", "other"];
    assert.deepEqual(keys({ favorites: ["steam_app_90"] }), ["favorites", ...defaults]);
    assert.deepEqual(keys({ rowOrder: ["other"] }), ["other", ...defaults.slice(0, -1)]);
    assert.deepEqual(keys({}, []), defaults.slice(2));
});

test("universal Steam search merges installed and owned games and routes catalog actions", () => {
    const settings = games.normalize({ hidden: ["steam_app_7"] });
    const installed = { appid: "1", name: "Space Game", card: "file:///art", installed: true, client: "flatpak" };
    const owned = { appid: "2", name: "Space Adventure" };
    const library = games.dashboard([], [installed], { recent: [owned], owned: [owned] }, {}, settings).all;
    const catalog = [
        { appid: "1", name: "Space Game", card: "https://store.example/art" },
        owned, { appid: "3", name: "Space Race" }, { appid: "3", name: "Space Race" },
        { appid: "4", name: "Free Space", free: true }, { appid: "7", name: "Hidden Space" }
    ];
    const results = games.searchResults(library, catalog, settings, "space");
    assert.equal(results.local.map(game => game.appid).join(","), "1,2");
    assert.equal(results.steam.map(game => game.appid).join(","), "3,4");
    assert.equal(results.local[0].card, installed.card);
    assert.equal(results.local[0].client, "flatpak");
    assert.equal(results.local[1].owned, true);
    assert.equal(results.local.map(game => games.steamAction(game, true)).join(","), "play,install");
    assert.equal(results.steam.map(game => games.steamAction(game, true)).join(","), "store,install");
    assert.equal(games.steamAction(results.steam[0], false), "setup");
    assert.equal(games.searchResults(library, [], settings, "space").local.length, 2);
});
