const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const ui = path.join(__dirname, "../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui");
const catalog = fs.readFileSync(path.join(ui, "gtv/catalog.js"), "utf8").replace(/^\.pragma library$/m, "");
const Catalog = vm.runInNewContext(catalog + "\n({ titleLink, normaliseId, preferredPlayer, youtubeLink })");
const xflowlab = { key: "xflowlab", storageId: "io.github.cjng20u.xflowlab.desktop" };

test("xFlowLab selects IMDb first and supports TMDB for both media types", () => {
    assert.equal(Catalog.titleLink(xflowlab, { type: "movie", imdbId: "tt0133093", tmdbId: 603 }),
        "xflowlab://movie/tt0133093");
    assert.equal(Catalog.titleLink(xflowlab, { type: "series", id: "tt0944947" }),
        "xflowlab://series/tt0944947");
    assert.equal(Catalog.titleLink(xflowlab, { type: "movie", imdbId: "invalid", tmdbId: 603 }),
        "xflowlab://movie/tmdb/603");
    assert.equal(Catalog.titleLink(xflowlab, { type: "tv", tmdbId: "1399" }),
        "xflowlab://series/tmdb/1399");
});

test("unknown types and unusable identifiers have no link", () => {
    assert.equal(Catalog.titleLink(xflowlab, { type: "channel", id: "tt0944947" }), "");
    assert.equal(Catalog.titleLink(xflowlab, { type: "movie", id: "tt0133093/extra", tmdbId: "603;other" }), "");
    assert.equal(Catalog.titleLink(xflowlab, { type: "series", id: "1399" }), "");
});

test("Stremio keeps its verified title link and other players get a normal launch", () => {
    const deeplink = "stremio:///detail/movie/tt0133093";
    const item = { type: "movie", id: "tt0133093", deeplink };
    assert.equal(Catalog.titleLink({ key: "stremio", path: "stremio.desktop" }, item), deeplink);
    assert.equal(Catalog.titleLink({ key: "stremio" }, item), "");
    assert.equal(Catalog.titleLink({ key: "nuvio", path: "nuvio.desktop" }, item), "");
});

function launcher() {
    const home = fs.readFileSync(path.join(ui, "HomeScreen.qml"), "utf8");
    const names = ["q", "toTitle", "activate", "playTitle", "openTitle",
        "launchTitle", "updateTitleLaunch", "finishTitleLaunch"];
    const methods = names.map(name => {
        const match = home.match(new RegExp(`^    function ${name}\\([^\\n]+\\n[\\s\\S]+?^    }`, "m"));
        assert.ok(match, `Missing HomeScreen function ${name}`);
        return match[0];
    });
    const commands = [];
    const callbacks = [];
    const activations = [];
    const ordinaryLaunches = [];
    let overlayFocus = 0;
    let restoredFocus = 0;
    const titleTasks = {
        rows: [],
        get count() { return this.rows.length; },
        makeModelIndex(row) { return { row }; },
        data(index, role) { return this.rows[index.row][role]; },
        requestActivate(index) { activations.push(index.row); }
    };
    const titleLaunchTimeout = {
        running: false,
        start() { this.running = true; },
        stop() { this.running = false; }
    };
    const scope = {
        Catalog,
        titlePlayer: () => xflowlab,
        pendingTitleLaunch: null,
        titleLaunchReturnFocus: null,
        lastFocus: { visible: true, forceActiveFocus() { restoredFocus++; } },
        restoreFocus() { restoredFocus++; },
        fileUrl: value => value || "",
        titleTasks,
        titleLaunchTimeout,
        titleLaunchOverlay: { forceActiveFocus() { overlayFocus++; } },
        TaskManager: { AbstractTasksModel: Object.fromEntries(
            ["AppId", "IsWindow", "IsActive", "IsMinimized"].map(role => [role, role])) },
        openApp(...args) { ordinaryLaunches.push(args); },
        run(command, callback) { commands.push(command); callbacks.push(callback); },
        Bigscreen: {
            NavigationSoundEffects: { playClickedSound() {} },
            NavigationRumble: { playConfirmRumble() {} }
        }
    };
    scope.root = scope;
    const context = vm.createContext(scope);
    vm.runInContext(methods.join("\n"), context);
    const actions = {
        home: /function onToggleHomeScreen\(\) \{\s*(root\.finishTitleLaunch\(\);)/,
        back: /id: titleLaunchOverlay[\s\S]+?Bigscreen\.BackHandler\.onActivated: ([^\n]+)/,
        timeout: /id: titleLaunchTimeout[\s\S]+?onTriggered: \{([\s\S]+?)\}/
    };
    return {
        scope, commands, callbacks, activations, ordinaryLaunches,
        get overlayFocus() { return overlayFocus; },
        get restoredFocus() { return restoredFocus; },
        select(title) { scope.activate(scope.toTitle(title)); },
        setTasks(rows) { titleTasks.rows = rows; scope.updateTitleLaunch(); },
        cancel(reason) {
            assert.match(home, actions[reason]);
            vm.runInContext(home.match(actions[reason])[1], context);
        },
        assertFinished() {
            assert.equal(scope.pendingTitleLaunch, null);
            assert.equal(scope.titleLaunchReturnFocus, null);
            assert.equal(titleLaunchTimeout.running, false);
        }
    };
}

const task = (overrides = {}) => ({
    AppId: "io.github.cjng20u.xflowlab",
    IsWindow: true,
    IsActive: false,
    IsMinimized: false,
    ...overrides
});

test("cold launch waits for the matching foreground window", () => {
    const launch = launcher();
    launch.select({ type: "series", tmdbId: "1399" });
    assert.deepEqual(launch.commands, ["gio open 'xflowlab://series/tmdb/1399'"]);
    launch.callbacks[0](0);
    launch.setTasks([task({ AppId: "other", IsActive: true }), task({ IsWindow: false, IsActive: true })]);
    assert.ok(launch.scope.pendingTitleLaunch);
    assert.deepEqual(launch.activations, []);
    launch.setTasks([task({ IsActive: true })]);
    launch.assertFinished();
    assert.equal(launch.restoredFocus, 1);
});

test("50 consecutive Top Picks keep their IDs and activate the existing window exactly once each", () => {
    const launch = launcher();
    for (let i = 0; i < 50; i++) {
        const id = `tt${1000000 + i}`;
        launch.setTasks([task({ IsMinimized: true })]);
        launch.select({ type: "movie", imdbId: id });
        assert.equal(launch.commands[i], `gio open 'xflowlab://movie/${id}'`);
        assert.equal(launch.activations.length, i);
        launch.callbacks[i](0);
        launch.setTasks([task({ IsActive: true, IsMinimized: true })]);
        assert.ok(launch.scope.pendingTitleLaunch);
        assert.equal(launch.activations.length, i + 1);
        launch.setTasks([task({ IsActive: true })]);
        launch.assertFinished();
    }
    assert.equal(launch.commands.length, 50);
    assert.equal(launch.overlayFocus, 50);
    assert.equal(launch.restoredFocus, 50);
});

test("rapid selections are ignored and Home and Back invalidate pending callbacks", () => {
    for (const key of ["home", "back"]) {
        const launch = launcher();
        launch.select({ type: "movie", tmdbId: 603 });
        launch.select({ type: "movie", tmdbId: 604 });
        assert.deepEqual(launch.commands, ["gio open 'xflowlab://movie/tmdb/603'"]);
        assert.equal(launch.overlayFocus, 1);
        launch.cancel(key);
        launch.assertFinished();
        launch.select({ type: "movie", tmdbId: 605 });
        launch.setTasks([task()]);
        launch.callbacks[0](0);
        assert.deepEqual(launch.activations, []);
        launch.callbacks[1](0);
        assert.deepEqual(launch.activations, [0]);
        launch.setTasks([task({ IsActive: true })]);
        launch.assertFinished();
    }
});

test("dispatch failure and activation timeout clear the overlay and allow another selection", () => {
    const launch = launcher();
    launch.select({ type: "movie", tmdbId: 603 });
    launch.callbacks[0](1);
    launch.assertFinished();
    assert.deepEqual(launch.ordinaryLaunches, []);
    launch.select({ type: "movie", tmdbId: 604 });
    launch.callbacks[1](0);
    launch.setTasks([task()]);
    launch.cancel("timeout");
    launch.assertFinished();
    launch.select({ type: "movie" });
    launch.scope.activate({ kind: "app", app: xflowlab });
    assert.equal(launch.commands.length, 2);
    assert.deepEqual(launch.ordinaryLaunches, [[xflowlab, ""], [xflowlab]]);
});

test("desktop adapters use verified title formats and fall back when unavailable", () => {
    const stremio = { key: "stremio", path: "stremio.desktop", takesUri: true };
    const nuvio = { key: "nuvio", path: "nuvio.desktop", takesUri: true };
    assert.equal(Catalog.titleLink(stremio, { type: "movie", imdbId: "tt0133093" }),
        "stremio:///detail/movie/tt0133093/tt0133093");
    assert.equal(Catalog.titleLink(nuvio, { type: "tv", tmdbId: 1399 }),
        "nuvio://meta?type=series&id=tmdb%3A1399");
    assert.equal(Catalog.titleLink({ ...nuvio, takesUri: false }, { type: "movie", imdbId: "tt0133093" }), "");
    assert.equal(Catalog.preferredPlayer([xflowlab, stremio], "stremio"), stremio);
    assert.equal(Catalog.preferredPlayer([xflowlab, stremio], "nuvio"), xflowlab);
    assert.equal(Catalog.preferredPlayer([], "automatic"), null);
});

test("YouTube adapters receive only canonical watch URLs", () => {
    assert.equal(Catalog.youtubeLink({ id: "dQw4w9WgXcQ", url: "https://wrong.example" }),
        "https://www.youtube.com/watch?v=dQw4w9WgXcQ");
    assert.equal(Catalog.youtubeLink({ id: "bad&tv=0" }), "");
});
