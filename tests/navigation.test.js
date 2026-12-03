// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const ui = path.join(__dirname, "../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui");
const home = fs.readFileSync(path.join(ui, "HomeScreen.qml"), "utf8");
const tile = fs.readFileSync(path.join(ui, "gtv/GtvAppTile.qml"), "utf8");
const Qt = { Key_Return: 1, Key_Enter: 2, Key_Select: 3, Key_Space: 4,
    Key_Back: 5, Key_Escape: 6, Key_Menu: 7, Key_Up: 8, Key_Down: 9 };

function functionSource(source, name, indent = "    ") {
    const match = source.match(new RegExp(`^${indent}function ${name}\\([^\\n]+\\n[\\s\\S]+?^${indent}}`, "m"));
    assert.ok(match, `Missing function ${name}`);
    return match[0];
}

function handler(source, declaration, indent, context) {
    const start = source.indexOf(`${indent}${declaration}`);
    assert.ok(start >= 0, `Missing ${declaration}`);
    const body = source.slice(start + indent.length + declaration.length);
    const end = body.indexOf(`\n${indent}}`);
    assert.ok(end >= 0);
    return vm.runInContext(`(event) => {${body.slice(0, end)}\n}`, context);
}

test("OK auto-repeat press and release events never decide the gesture", () => {
    let launches = 0;
    let menus = 0;
    let running = false;
    const scope = {
        Qt, heldKey: 0, menuOnHold: true,
        holdTimer: { start() { running = true; }, stop() { running = false; } },
        activated() { launches++; },
        menuRequested() { menus++; }
    };
    scope.tile = scope;
    const context = vm.createContext(scope);
    vm.runInContext(["isActivationKey", "cancelKeyHold"].map(name => functionSource(tile, name)).join("\n"), context);
    const press = handler(tile, "Keys.onPressed: event => {", "    ", context);
    const release = handler(tile, "Keys.onReleased: event => {", "    ", context);
    const timeout = handler(tile, "onTriggered: {", "        ", context);
    const key = Qt.Key_Return;

    press({ key, isAutoRepeat: true });
    assert.equal(running, false);
    press({ key, isAutoRepeat: false });
    for (let i = 0; i < 10; i++) {
        const repeatPress = { key, isAutoRepeat: true };
        const repeatRelease = { key, isAutoRepeat: true };
        release(repeatRelease);
        press(repeatPress);
        assert.equal(repeatPress.accepted && repeatRelease.accepted, true);
    }
    assert.equal(running, true);
    assert.equal(launches, 0);
    timeout();
    release({ key, isAutoRepeat: false });
    assert.equal(menus, 1);
    assert.equal(launches, 0);
    assert.equal(running, false);

    press({ key, isAutoRepeat: false });
    release({ key, isAutoRepeat: true });
    release({ key, isAutoRepeat: false });
    assert.equal(launches, 1);
});

test("the existing app menu handles repeat, Back and Add/Remove without launching", () => {
    const app = { id: "example", storageId: "example.desktop", name: "Example" };
    const configuration = { hiddenApps: "[]", pinnedApps: "[]" };
    let launches = 0;
    let focusCount = 0;
    const target = { visible: true, enabled: true, forceActiveFocus() { focusCount++; } };
    const popup = { open() { this.opened = true; }, close() { this.opened = false; } };
    const scope = {
        Qt, Plasmoid: { configuration }, curatedApps: [], gameLibrary: [], actionsPopup: popup,
        get yourApps() { return JSON.parse(configuration.pinnedApps).includes(app.id) ? [app] : []; },
        get pinnedIds() { return JSON.parse(configuration.pinnedApps); },
        get hiddenKeys() { return JSON.parse(configuration.hiddenApps); },
        openApp() { launches++; },
        i18n: (text, arg) => text.replace("%1", arg),
        Bigscreen: { NavigationSoundEffects: { playClickedSound() {} } }
    };
    scope.root = scope;
    const context = vm.createContext(scope);
    vm.runInContext(["inYourApps", "addToYourApps", "removeFromYourApps", "openAppActions"]
        .map(name => functionSource(home, name)).join("\n"), context);
    const popupSource = home.slice(home.indexOf("id: actionsPopup"));
    const list = { currentIndex: 0 };
    scope.actionList = list;
    Object.defineProperty(scope, "currentIndex", { get: () => list.currentIndex });
    list.runCurrent = vm.runInContext(`(${functionSource(popupSource, "runCurrent", "                ")})`, context);
    const press = handler(popupSource, "Keys.onPressed: (event) => {", "                ", context);
    const closed = handler(popupSource, "onClosed: {", "        ",
        vm.createContext({ get returnTo() { return popup.returnTo; }, set returnTo(item) { popup.returnTo = item; } }));

    scope.openAppActions(app, target);
    assert.deepEqual(Array.from(popup.actions, action => action.text), ["Open Example", "Add to Your apps", "Add to Steam tab"]);
    press({ key: Qt.Key_Return, isAutoRepeat: true });
    assert.equal(popup.opened, true);
    const down = { key: Qt.Key_Down, accepted: true };
    scope.Bigscreen.NavigationSoundEffects.playMovingSound = () => {};
    press(down);
    assert.equal(down.accepted, false);
    press({ key: Qt.Key_Back, isAutoRepeat: false });
    assert.equal(popup.opened, false);
    closed();
    assert.equal(focusCount, 1);
    assert.equal(popup.returnTo, null);

    scope.openAppActions(app, target);
    list.currentIndex = 1;
    press({ key: Qt.Key_Return, isAutoRepeat: false });
    assert.deepEqual(JSON.parse(configuration.pinnedApps), ["example"]);
    scope.openAppActions(app, target);
    assert.equal(popup.actions[1].text, "Remove from Your apps");
    press({ key: Qt.Key_Return, isAutoRepeat: false });
    assert.deepEqual(JSON.parse(configuration.pinnedApps), []);
    assert.equal(launches, 0);
});

test("every top bar button dispatches its own destination", () => {
    const routes = [];
    const weatherChip = {};
    const context = vm.createContext({
        weatherChip,
        tabSearch: {},
        root: {
            tabForPage() { return null; },
            openSearch() { routes.push(8); },
            openPage(page) { routes.push(page); },
            runAction(action) { routes.push(action); },
            openWeatherPicker(chip) { assert.equal(chip, weatherChip); routes.push("weather"); }
        }
    });
    const destinations = {
        tabSearch: 8, tabHome: 0, tabLive: 1, tabGames: 5, tabMusic: 6, tabApps: 2, tabStore: 7,
        tabWatchlist: 4, tabHomeControl: "kcm_mediacenter_kdeconnect", tabSettings: 3, weatherChip: "weather"
    };
    for (const [id, destination] of Object.entries(destinations)) {
        const action = home.match(new RegExp(`id: ${id}\\b(?:(?!id:)[\\s\\S])*?onActivated: ([^\\n]+)`));
        assert.ok(action, `Missing action on ${id}`);
        const control = id === "weatherChip" ? "weather" : "tab";
        const component = id === "weatherChip" ? "GtvWeather" : "GtvTab";
        const source = fs.readFileSync(path.join(ui, "gtv", component + ".qml"), "utf8");
        let focused = false;
        context.Qt = { MouseFocusReason: 1 };
        context[control] = {
            forceActiveFocus(reason) { focused = reason === context.Qt.MouseFocusReason; },
            activated() { vm.runInContext(action[1], context); }
        };
        handler(source, "onClicked: {", "        ", context)();
        assert.equal(focused, true);
        assert.equal(routes.at(-1), destination);
    }
    assert.equal(routes.length, 11);
});

test("focus restoration uses the current page when its previous tile disappears", () => {
    let restored = "";
    const currentPage = 5;
    const scope = {
        currentPage, pendingTitleLaunch: false, lastFocus: { visible: false },
        gamesPage: { focusFirst() { restored = "games"; return true; } },
        youtubeDialog: { opened: false, restoreFocus() { restored = "youtube"; } },
        homePage: {}, livePage: {}, appsPage: {}, settingsPage: {}, watchlistPage: {}, musicPage: {}, storePage: {}, searchPage: {},
        Bigscreen: { NavigationSoundEffects: { playMovingSound() {} } }
    };
    const context = vm.createContext(scope);
    vm.runInContext(functionSource(home, "restoreFocus") + "\n" + functionSource(home, "focusPage"), context);
    scope.restoreFocus();
    assert.equal(restored, "games");
    scope.youtubeDialog.opened = true;
    scope.restoreFocus();
    assert.equal(restored, "youtube");
});

test("the primary pill follows the six-page navigation order", () => {
    const start = home.indexOf("id: mainTabs");
    const end = home.indexOf("// Secondary pill", start);
    const ids = Array.from(home.slice(start, end).matchAll(/id: (tab\w+)/g), match => match[1]);
    assert.deepEqual(ids, ["tabHome", "tabLive", "tabGames", "tabMusic", "tabApps", "tabStore"]);
});

test("Search starts the leading row and the top-bar focus chain is bidirectional", () => {
    const topBar = home.slice(home.indexOf("id: topBar"), home.indexOf("// ---- Weather city picker"));
    const leadingRow = topBar.slice(topBar.indexOf("        Row {"), topBar.indexOf("// Main navigation"));
    const leadingChildren = Array.from(leadingRow.matchAll(/^            (\w+) \{/gm), match => match[1]);
    assert.deepEqual(leadingChildren, ["GtvTab"]);
    assert.match(leadingRow, /GtvTab \{\s+id: tabSearch\b/);

    const order = ["tabSearch", "tabHome", "tabLive", "tabGames", "tabMusic", "tabApps", "tabStore",
        "tabWatchlist", "tabHomeControl", "tabSettings", "weatherChip"];
    const controls = Array.from(topBar.matchAll(/id: (tab\w+|weatherChip)\b/g));
    assert.deepEqual(controls.map(match => match[1]), order);
    for (const [index, control] of controls.entries()) {
        const body = topBar.slice(control.index, controls[index + 1]?.index);
        assert.equal(body.match(/KeyNavigation\.left: (\w+)/)?.[1], order[index - 1], order[index]);
        assert.equal(body.match(/KeyNavigation\.right: (\w+)/)?.[1], order[index + 1], order[index]);
    }
});
