// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const ui = path.join(__dirname, "../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui");
const load = (file, exports) => vm.runInNewContext(fs.readFileSync(path.join(ui, "gtv", file + ".js"), "utf8")
    .replace(".pragma library", "") + "\n({" + exports + "})");
const store = load("store", "records, search, searchApplications, status, terminal");
const catalog = load("catalog", "describe, preferredPlayer, players, videoDesktopAdapters, youtubeLink");
const home = fs.readFileSync(path.join(ui, "HomeScreen.qml"), "utf8");
const source = name => {
    const result = home.match(new RegExp("^    function " + name + "\\([^\\n]+\\n[\\s\\S]+?^    }", "m"));
    assert.ok(result, "missing " + name);
    return result[0];
};
const appId = "rocks.shy.VacuumTube";

test("store records preserve installed scope, curated identity, updates and web shortcuts", () => {
    const stremio = { id: "com.stremio.Stremio", kind: "flatpak", name: "Stremio" };
    const ref = "app/com.stremio.Stremio/x86_64/stable";
    const data = store.records({
        catalog: [stremio, { id: "netflix", kind: "web", name: "Netflix" }],
        installed: [
            { id: stremio.id, ref, scope: "user", origin: "flathub", update: true },
            { id: stremio.id, ref, scope: "system", origin: "flathub" }
        ]
    }, []);
    assert.equal(store.status(data.featured[0]), "update");
    assert.equal(data.featured[0].scope, "user");
    assert.equal(store.status(data.featured[1]), "web");
    assert.equal(data.installed.length, 2);
    assert.notEqual(data.installed[0].uid, data.installed[1].uid);
    assert.equal(store.search(data, " STREMIO ").length, 1);
    assert.equal(store.terminal({ status: "cancelled" }), true);
    assert.equal(store.terminal({ status: "running" }), false);
});

test("transaction refresh scans the drawer and detects a newly installed preferred player", () => {
    const scope = {
        Catalog: catalog,
        Games: { isGame: () => false },
        scannedApps: [],
        removedStoreIds: [],
        installedApps: [],
        refreshSteamLocal() { steamScans++; },
        scanApps(done) {
            scans++;
            scope.applyScan(JSON.stringify([
                { id: "com.stremio.Stremio.desktop", name: "Stremio", categories: ["Video"], path: "/stremio.desktop" },
                { id: appId + ".desktop", name: "VacuumTube", categories: [], path: "/vacuumtube.desktop" },
                { id: "utility.desktop", name: "Utility", categories: [], path: "/utility.desktop" },
            ]));
            done();
        }
    };
    let scans = 0;
    let steamScans = 0;
    const context = vm.createContext(scope);
    vm.runInContext(source("applyScan") + "\n" + source("refreshAfterStore"), context);
    scope.refreshAfterStore({ operation: "install", status: "completed" });
    assert.equal(scans, 1);
    assert.equal(steamScans, 1);
    assert.equal(scope.scannedApps.length, 3);
    const providers = scope.scannedApps.filter(app => catalog.players.includes(app.key));
    assert.equal(catalog.preferredPlayer(providers, "stremio").name, "Stremio");
    const videoApps = scope.scannedApps.filter(app => catalog.videoDesktopAdapters.includes(app.key));
    assert.equal(catalog.preferredPlayer(videoApps, "vacuumtube").name, "VacuumTube");
});

test("uninstall clears obsolete shortcuts, preserves other apps, and resets an unavailable provider", () => {
    const app = { id: appId, key: "vacuumtube" };
    const configuration = { pinnedApps: "", games: "", youtubePlayer: app.key, moviePlayer: "stremio" };
    const scope = {
        Plasmoid: { configuration }, pinnedIds: [app.id, "other"],
        gameSettings: { pinned: [app.id], hidden: [], order: [app.id, "other"], favorites: ["other"] },
        installedApps: [app], scannedApps: [], removedStoreIds: [], curatedApps: [],
        scanApps(done) { done(); },
        refreshSteamLocal() {}
    };
    const context = vm.createContext(scope);
    vm.runInContext(source("saveGameSettings") + "\n" + source("refreshAfterStore"), context);
    scope.refreshAfterStore({ operation: "uninstall", appId: app.id, status: "completed" });
    assert.deepEqual(JSON.parse(configuration.pinnedApps), ["other"]);
    assert.deepEqual(JSON.parse(configuration.games), { pinned: [], hidden: [], order: ["other"], favorites: ["other"] });
    assert.equal(configuration.youtubePlayer, "automatic");
    assert.equal(configuration.moviePlayer, "stremio");
    assert.ok(scope.removedStoreIds.includes(app.id));
});

test("VacuumTube uses the upstream Flatpak deep-link syntax and falls back to the browser", () => {
    const calls = [];
    const scope = {
        Catalog: catalog, pendingTitleLaunch: false, browserVideoApp: { key: "browser" },
        q: value => "'" + value + "'",
        run(command, callback) {
            calls.push(command);
            if (callback) {
                callback(1);
            }
        }
    };
    scope.root = scope;
    const context = vm.createContext(scope);
    vm.runInContext(source("openVideo"), context);
    scope.openVideo({ key: "vacuumtube", id: appId }, { id: "dQw4w9WgXcQ" });
    assert.equal(calls[0], "flatpak run rocks.shy.VacuumTube -- --deeplink 'https://www.youtube.com/watch?v=dQw4w9WgXcQ'");
    assert.equal(calls[1], "gio open 'https://www.youtube.com/watch?v=dQw4w9WgXcQ'");
});

test("universal search keeps Store metadata and deduplicates installed desktop aliases", () => {
    const player = { id: "example.Player", name: "Media Player", summary: "Watch videos", artwork: "https://example.com/art",
        aliases: ["player"], kind: "flatpak" };
    const editor = { id: "example.Editor", name: "Video Editor", kind: "flatpak" };
    const local = [{ id: "player.desktop", name: "Media Player", icon: "media-player" }];
    const data = store.records({ catalog: [player, editor] }, local);
    const results = store.searchApplications(data, local, "video", []);
    assert.equal(results.installed.length, 1);
    assert.equal(results.installed[0].desktop.icon, "media-player");
    assert.equal(results.installed[0].artwork, player.artwork);
    assert.equal(results.available.length, 1);
    assert.equal(results.available[0].uid, "catalog/" + editor.id);
    assert.equal(results.available[0].installed, false);
    assert.equal(store.searchApplications(data, local, "media player", []).installed.length, 1);
});
