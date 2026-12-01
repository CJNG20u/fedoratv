const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const ui = path.join(__dirname, "../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui");
const catalog = fs.readFileSync(path.join(ui, "gtv/catalog.js"), "utf8").replace(/^\.pragma library$/m, "");
const Catalog = vm.runInNewContext(catalog + "\n({ titleLink })");
const xflowlab = { key: "xflowlab" };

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

test("title activation uses the system URI handler and falls back if dispatch fails", () => {
    const home = fs.readFileSync(path.join(ui, "HomeScreen.qml"), "utf8");
    const methods = ["q", "toTitle", "activate", "playTitle", "openTitle"].map(name => {
        const match = home.match(new RegExp(`^    function ${name}\\([^\\n]+\\n[\\s\\S]+?^    }`, "m"));
        assert.ok(match, `Missing HomeScreen function ${name}`);
        return match[0];
    });
    const commands = [];
    const launches = [];
    let exitCode = 0;
    const openApp = (...args) => launches.push(args);
    const scope = {
        Catalog,
        defaultPlayer: xflowlab,
        openApp,
        root: { openApp, fileUrl: value => value || "" },
        run(command, callback) { commands.push(command); callback(exitCode); },
        Bigscreen: {
            NavigationSoundEffects: { playClickedSound() {} },
            NavigationRumble: { playConfirmRumble() {} }
        },
        Plasmoid: { showAppLaunchScreen() {} }
    };
    const { activate, toTitle } = vm.runInNewContext(methods.join("\n") + "\n({ activate, toTitle })", scope);
    activate(toTitle({ type: "series", tmdbId: "1399" }));
    assert.deepEqual(commands, ["gio open 'xflowlab://series/tmdb/1399'"]);
    assert.deepEqual(launches, []);

    exitCode = 1;
    activate(toTitle({ type: "movie", imdbId: "tt0133093" }));
    activate(toTitle({ type: "movie" }));
    activate({ kind: "app", app: xflowlab });
    assert.equal(commands.length, 2);
    assert.deepEqual(launches, [[xflowlab], [xflowlab, ""], [xflowlab]]);
});
