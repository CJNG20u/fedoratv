// SPDX-FileCopyrightText: 2015 Marco Martin <mart@kde.org>
// SPDX-FileCopyrightText: 2019 Aditya Mehra <aix.m@outlook.com>
// SPDX-FileCopyrightText: 2025 Devin Lin <devin@kde.org>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Google TV-style homescreen (user-space override of the upstream HomeScreen.qml).
// Original: /usr/share/plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui/HomeScreen.qml
//
// Layout (Home): full-bleed hero across the top 62% (behind the nav bar),
// "Top picks for you" 16:9 posters overlapping the hero's faded bottom edge,
// then "Your apps" as circular tiles.
// Nav bar: avatar | (Search  Home  Live  Apps) | (+ Watchlist, Home control, Settings)  ...  weather  Plasma TV  clock
//
// D-pad map:
//   Nav bar:  Left/Right = move, Down = into the page, OK = activate
//   Rows:     Left/Right = move in row, Up/Down = previous/next row (Up from the top = nav bar)
//   Menu:     on a poster / the hero = actions (open in app, details, watchlist)
//             on an app (Your apps, Live, Apps tab) = open, add to / remove from Your apps
//   Back:     content -> nav bar -> "Home" tab -> Bigscreen home overlay (upstream behaviour)
//
// Live feeds: ${XDG_CACHE_HOME:-~/.cache}/fedoratv/feed.json, written by
// fedoratv-feed.py (fedoratv-feed.timer). Re-read every 5 minutes.

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import QtQuick.Window
import QtCore

import org.kde.plasma.plasmoid
import org.kde.plasma.plasma5support as P5Support
import org.kde.taskmanager as TaskManager
import org.kde.kirigami as Kirigami
import org.kde.bigscreen as Bigscreen
import org.kde.private.biglauncher 1.0

import "gtv"
import "gtv/home.js" as Home
import "gtv/catalog.js" as Catalog
import "gtv/games.js" as Games

FocusScope {
    id: root

    // ---- Properties read by main.qml -------------------------------------
    readonly property bool blurBackground: false
    readonly property bool darkenBackground: true

    // ---- Layout metrics --------------------------------------------------
    readonly property real u: Math.max(0.6, Screen.height / 1080)
    readonly property real sideMargin: 96 * u
    readonly property real cardW: 280 * u
    readonly property real cardH: 158 * u
    readonly property real barTop: 36 * u
    readonly property real barH: 64 * u
    // Where page content starts on pages without a hero
    readonly property real contentTop: barTop + barH + 16 * u
    readonly property real heroH: Math.round(height * 0.62)
    readonly property real heroOverlap: 150 * u
    // "Top picks": exactly 5 posters across the usable width
    readonly property real posterSpacing: 24 * u
    readonly property real posterW: Math.floor((width - 2 * sideMargin - 4 * posterSpacing) / 5)
    readonly property real circleD: 88 * u
    readonly property color pageColor: "#0B0D12"

    // Stack order also indexes the page focus and navigation targets.
    property int currentPage: 0
    onCurrentPageChanged: {
        if (currentPage === 5) {
            refreshSteam(false);
        } else {
            steamArtworkNext = null;
        }
    }
    property Item lastFocus: null
    property real zoomScale: 1

    transform: Scale {
        origin.x: root.width / 2
        origin.y: root.height / 2
        xScale: root.zoomScale
        yScale: root.zoomScale
    }

    // Same focus/unfocus behaviour as upstream: fade out when an app window is active
    states: [
        State {
            name: "focused"
            when: root.Window.activeFocusItem !== null
            PropertyChanges { root.opacity: 1; root.zoomScale: 1 }
            StateChangeScript { script: root.returnToLauncher() }
        },
        State {
            name: "unfocused"
            when: root.Window.activeFocusItem === null
            PropertyChanges { root.opacity: 0; root.zoomScale: 1.1 }
            StateChangeScript {
                // Upstream HACK: xwaylandvideobridge interferes with bigscreen's focus
                script: Plasmoid.executeCommand("pkill -f xwaylandvideobridge")
            }
        }
    ]
    transitions: Transition {
        to: "focused"
        ParallelAnimation {
            OpacityAnimator { duration: 300 }
            NumberAnimation { target: root; property: "zoomScale"; duration: 600; easing.type: Easing.OutExpo }
        }
    }

    // Remember where the user was so returning from an app restores the D-pad position
    Connections {
        target: root.Window
        function onActiveFocusItemChanged() {
            const item = root.Window.activeFocusItem;
            if (item && root.activeFocus && !titleLaunchOverlay.activeFocus) {
                if (item === tabSearch) {
                    tabSearch.previousFocus = root.lastFocus;
                }
                root.lastFocus = item;
            }
        }
    }

    // ---- Back key: content -> nav bar -> Home tab -> home overlay ----------
    Bigscreen.BackHandler.enabled: !titleLaunchOverlay.visible && !tabHome.activeFocus
        && !actionsPopup.opened && !weatherDialog.opened && !youtubeDialog.opened
        && !searchPage.keyboardOpen && !customizeHome.opened && !systemUpdate.visible
        && !musicPage.dialogOpen && !storePage.dialogOpen
    Bigscreen.BackHandler.onActivated: {
        Bigscreen.NavigationRumble.playNavigationRumble();
        if (root.currentPage === 8) {
            root.closeSearch();
        } else if (root.tabBarHasFocus()) {
            root.currentPage = 0;
            tabHome.forceActiveFocus();
        } else {
            root.focusTabBar();
        }
    }

    // ---- Helpers ---------------------------------------------------------
    function returnToLauncher() {
        restoreFocus();
        loadHistory();
        if (currentPage === 5 || steamLaunchPending) {
            steamLaunchPending = false;
            scanApps();
            refreshSteamLocal();
        }
    }

    function restoreFocus() {
        if (pendingTitleLaunch) {
            titleLaunchOverlay.forceActiveFocus();
        } else if (youtubeDialog.opened) {
            youtubeDialog.restoreFocus();
        } else if (lastFocus && lastFocus.visible) {
            lastFocus.forceActiveFocus();
        } else if (!focusPage()) {
            tabForPage(currentPage).forceActiveFocus();
        }
    }

    function tabForPage(page) {
        return [tabHome, tabLive, tabApps, tabSettings, tabWatchlist, tabGames, tabMusic, tabStore, tabSearch][page];
    }

    function tabBarHasFocus() {
        return topBar.activeFocus;
    }

    function focusTabBar() {
        Bigscreen.NavigationSoundEffects.playMovingSound();
        tabForPage(currentPage).forceActiveFocus();
    }

    function focusPage() {
        const page = [homePage, livePage, appsPage, settingsPage, watchlistPage, gamesPage, musicPage, storePage, searchPage][currentPage];
        if (page.focusFirst()) {
            Bigscreen.NavigationSoundEffects.playMovingSound();
            return true;
        }
        return false;
    }

    property int searchReturnPage: 0
    property Item searchReturnFocus
    function openSearch(returnTo) {
        if (currentPage !== 8) {
            searchReturnPage = currentPage;
            searchReturnFocus = returnTo;
            openPage(8);
            refreshSteamLocal();
            refreshSteamPersonal(false);
            storePage.prepareSearch();
        }
    }

    function closeSearch() {
        currentPage = searchReturnPage;
        const item = searchReturnFocus;
        searchReturnFocus = null;
        if (item && item.visible) {
            item.forceActiveFocus();
        } else if (!focusPage()) {
            tabForPage(currentPage).forceActiveFocus();
        }
    }

    function openPage(page) {
        currentPage = page;
        focusPage();
    }

    // Move to the previous/next visible, non-empty section; Up past the top goes to the nav bar
    function moveFocus(sections, from, dir) {
        let i = sections.indexOf(from) + dir;
        while (i >= 0 && i < sections.length) {
            const s = sections[i];
            if (s.visible && (s.count === undefined || s.count > 0)) {
                s.forceActiveFocus();
                return true;
            }
            i += dir;
        }
        if (dir < 0) {
            root.focusTabBar();
            return true;
        }
        return false;
    }

    // Scroll just enough to show `item` fully, keeping it clear of the nav bar
    // (topInset); the hero always scrolls back to the very top.
    function ensureVisible(flick, item, topInset) {
        const maxY = Math.max(0, flick.contentHeight - flick.height);
        let y = flick.contentY;
        if (item === hero) {
            y = 0;
        } else if (item.y - topInset - 8 * u < y) {
            y = item.y - topInset - 8 * u;
        } else if (item.y + item.height + 24 * u > y + flick.height) {
            y = item.y + item.height + 24 * u - flick.height;
        }
        scrollAnim.stop();
        scrollAnim.target = flick;
        scrollAnim.to = Math.min(maxY, Math.max(0, y));
        scrollAnim.restart();
    }

    function launchApp(storageId, name, icon) {
        if (!storageId || pendingTitleLaunch) {
            return;
        }
        Bigscreen.NavigationSoundEffects.playClickedSound();
        Bigscreen.NavigationRumble.playConfirmRumble();
        if (Plasmoid.applicationListModel.isApplicationRunning(storageId)) {
            Plasmoid.applicationListModel.maximizeApplication(storageId);
        } else {
            Plasmoid.showAppLaunchScreen(name, icon);
            Plasmoid.applicationListModel.runApplication(storageId);
        }
    }

    function runAction(action) {
        Bigscreen.NavigationSoundEffects.playClickedSound();
        Bigscreen.NavigationRumble.playConfirmRumble();
        if (action === "power") {
            if (Bigscreen.Global.launchReason === "swap") {
                Bigscreen.Global.swapSession();
            } else {
                Bigscreen.Global.promptLogoutGreeter("promptAll");
            }
        } else if (action === "search") {
            Plasmoid.openSearch();
        } else if (action === "settings") {
            Plasmoid.openSettings();
        } else {
            Plasmoid.openSettings(action);
        }
    }

    function openWeatherPicker(returnTo) {
        Bigscreen.NavigationSoundEffects.playClickedSound();
        weatherDialog.returnTo = returnTo;
        weatherDialog.open();
    }

    NumberAnimation {
        id: scrollAnim
        property: "contentY"
        duration: 260
        easing.type: Easing.OutCubic
    }

    // ---- Shell runner (executable engine) --------------------------------------
    // Used to read the feed cache, scan .desktop files and launch apps with a URL.
    property var shellPending: ({})
    property int shellNonce: 0
    P5Support.DataSource {
        id: shell
        engine: "executable"
        onNewData: (sourceName, data) => {
            disconnectSource(sourceName);
            const cb = root.shellPending[sourceName];
            delete root.shellPending[sourceName];
            if (cb) {
                cb(data["exit code"], String(data["stdout"] || ""));
            }
        }
    }
    function run(cmd, cb) {
        const src = cmd + " # fedoratv " + (++shellNonce);   // unique source per call
        shellPending[src] = cb || null;
        shell.connectSource(src);
        return src;
    }
    function cancelCommand(source) {
        if (source in shellPending) {
            delete shellPending[source];
            shell.disconnectSource(source);
        }
    }
    // POSIX single-quoting: values can never be interpreted by the shell
    function q(value) {
        return "'" + String(value).replace(/'/g, "'\\''") + "'";
    }

    // ---- Installed applications (see gtv/catalog.js) ---------------------------
    // Two live sources, merged by desktop id:
    //  - Plasma's application model (KSycoca; launches/raises via the applet)
    //  - fedoratv-apps.py: a direct scan of ~/.local/share/applications, the user
    //    and system Flatpak exports and /usr/share/applications. It catches apps
    //    KSycoca hasn't indexed yet and provides the .desktop path needed to open
    //    a title or video (deep link / URL) in a specific app.
    // Only whitelisted media/streaming/music/TV apps reach Home; browsers and
    // desktop utilities stay in the Apps tab.
    Instantiator {
        id: allInst
        model: Plasmoid.applicationListModel
        delegate: QtObject {
            required property var model
            readonly property var info: Catalog.describe({
                name: model.ApplicationNameRole ?? "",
                icon: model.ApplicationIconRole ?? "",
                comment: model.ApplicationCommentRole ?? "",
                storageId: model.ApplicationStorageIdRole ?? "",
                categories: model.ApplicationCategoriesRole ?? []
            })
        }
        onCountChanged: rescanTimer.restart()
    }
    function collect(inst) {
        const out = [];
        for (let i = 0; i < inst.count; ++i) {
            const o = inst.objectAt(i);
            if (o && o.info.storageId && !removedStoreIds.includes(o.info.id)) {
                out.push(o.info);
            }
        }
        return out;
    }

    property var scannedApps: []
    property var removedStoreIds: []
    property int appScanSequence: 0
    function scanApps(callback) {
        const sequence = ++appScanSequence;
        run('python3 -I "${XDG_DATA_HOME:-$HOME/.local/share}/fedoratv/scripts/fedoratv-apps.py"', (code, out) => {
            if (sequence !== root.appScanSequence) {
                if (callback) {
                    root.scanApps(callback);
                }
                return;
            }
            if (code === 0 && root.applyScan(out) && callback) {
                callback();
            }
        });
    }
    function applyScan(text) {
        try {
            const list = JSON.parse(text).map(x => Object.assign(Catalog.describe({
                name: x.name, icon: x.icon, comment: "", storageId: x.id, categories: x.categories
            }), { path: x.path, takesUrl: x.takesUrl, takesUri: x.takesUri,
                artwork: x.artwork, game: Games.isGame(x.categories, x.id) }));
            scannedApps = list;
            removedStoreIds = removedStoreIds.filter(id => !list.some(app => app.id === id));
            return true;
        } catch (err) {
            console.warn("fedoratv: app scan failed:", err);
            return false;
        }
    }
    Timer {
        interval: 30 * 60 * 1000
        repeat: true
        running: root.currentPage === 5 && root.activeFocus
        onTriggered: root.refreshSteam(false)
    }
    Timer {     // at startup, then every 10 minutes
        interval: 10 * 60 * 1000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: {
            root.scanApps();
            if (!root.steamLocal.clients) {
                root.refreshSteamLocal();
            }
        }
    }
    Timer {     // shortly after Plasma's app list changes (install/uninstall)
        id: rescanTimer
        interval: 3000
        onTriggered: root.scanApps()
    }

    readonly property var installedApps: {
        const byId = {};
        const out = [];
        for (const a of collect(allInst)) {
            byId[a.id] = Object.assign({}, a, { path: "", takesUrl: false, takesUri: false, scanOnly: false,
                game: Games.isGame(a.categories || [], a.id) });
            out.push(byId[a.id]);
        }
        for (const s of scannedApps) {
            if (byId[s.id]) {
                byId[s.id].path = s.path;
                byId[s.id].takesUrl = s.takesUrl;
                byId[s.id].takesUri = s.takesUri;
                byId[s.id].artwork = s.artwork;
                byId[s.id].game = s.game;
            } else {
                const e = Object.assign({}, s, { scanOnly: true });
                byId[s.id] = e;
                out.push(e);
            }
        }
        return out;
    }
    // One entry per whitelist key / app id (e.g. a distro + a Flatpak Kodi -> first wins)
    readonly property var drawerApps: installedApps.slice().sort((a, b) => a.name.localeCompare(b.name))
    readonly property var curatedApps: {
        const seen = {};
        // Whitelist order first, then apps found by their categories alphabetically
        return installedApps.filter(a => a.curated)
            .sort((a, b) => (a.rank - b.rank) || String(a.name).localeCompare(String(b.name))).filter(a => {
            if (seen[a.key]) {
                return false;
            }
            seen[a.key] = true;
            return true;
        });
    }
    // ---- "Your apps": auto-detected media apps, minus the ones removed, plus
    // any app added by hand (Menu on an app -> Add to / Remove from Your apps).
    // pinnedApps = app ids added by hand; hiddenApps = keys of removed media apps.
    function readList(text) {
        try {
            const v = JSON.parse(text || "[]");
            return Array.isArray(v) ? v : [];
        } catch (e) {
            return [];
        }
    }
    readonly property var pinnedIds: readList(Plasmoid.configuration.pinnedApps)
    readonly property var hiddenKeys: readList(Plasmoid.configuration.hiddenApps)
    readonly property var yourApps: {
        const list = curatedApps.filter(a => hiddenKeys.indexOf(a.key) === -1);
        for (const id of pinnedIds) {
            if (list.some(a => a.id === id)) {
                continue;
            }
            const app = installedApps.find(a => a.id === id);
            if (app) {
                list.push(app);
            }
        }
        return list;
    }
    function inYourApps(app) {
        return yourApps.some(a => a.id === app.id || (a.curated && a.key === app.key));
    }
    function addToYourApps(app) {
        Plasmoid.configuration.hiddenApps = JSON.stringify(hiddenKeys.filter(k => k !== app.key));
        const auto = curatedApps.some(a => a.key === app.key);
        if (!auto && pinnedIds.indexOf(app.id) === -1) {
            Plasmoid.configuration.pinnedApps = JSON.stringify(pinnedIds.concat([app.id]));
        }
    }
    function removeFromYourApps(app) {
        Plasmoid.configuration.pinnedApps = JSON.stringify(pinnedIds.filter(id => id !== app.id));
        if (curatedApps.some(a => a.key === app.key) && hiddenKeys.indexOf(app.key) === -1) {
            Plasmoid.configuration.hiddenApps = JSON.stringify(hiddenKeys.concat([app.key]));
        }
    }
    readonly property var gameSettings: {
        try {
            return Games.normalize(JSON.parse(Plasmoid.configuration.games));
        } catch (err) {
            return Games.normalize({});
        }
    }
    property var steamLocal: ({})
    property var steamPublic: ({})
    property var steamPersonal: ({})
    property var steamMetadata: ({})
    property bool steamArtworkBusy: false
    property var steamArtworkNext: null
    property bool steamScanning: false
    property bool steamLaunchPending: false
    property bool steamPersonalBusy: false
    property bool steamPublicBusy: false
    property var steamPublicIssues: ({})
    property string steamPublicRequest: ""
    readonly property string steamFeedStatus: {
        const hasCache = Object.values(steamPublic).some(row => row.length);
        const issues = Object.values(steamPublicIssues);
        if (steamPublicBusy || !steamPublicTime) {
            return hasCache ? "" : i18n("Loading Steam discovery…");
        }
        if (!issues.length) {
            return hasCache ? "" : i18n("Steam returned no discovery games.");
        }
        if (issues.every(issue => issue === "network")) {
            return hasCache ? i18n("Steam is offline. Showing saved discovery games.")
                : i18n("Steam is offline. Check your connection and retry.");
        }
        const sources = [steamPublicIssues.store ? i18n("Store") : "",
            steamPublicIssues.charts ? i18n("Charts") : ""].filter(Boolean).join(", ");
        return sources ? i18n("Steam discovery could not refresh: %1.", sources)
            : i18n("Steam discovery helper failed. Retry to reload the feeds.");
    }
    property int steamAccountRevision: 0
    property double steamPublicTime: 0
    property double steamPersonalTime: 0
    readonly property var steamRowTitles: ({
        favorites: i18n("Favorites"), recent: i18n("Recently Played"), installed: i18n("Installed Steam Games"),
        other: i18n("Other Games"), streaming: i18n("Game Streaming"), owned: i18n("Your Steam Library"),
        popular: i18n("Popular on Steam"), top_sellers: i18n("Top Sellers"),
        specials: i18n("Special Offers"), new_releases: i18n("New Releases")
    })
    readonly property var steamDashboard: Games.dashboard(installedApps, steamLocal.games || [],
        steamPersonal, steamPublic, gameSettings)
    readonly property var gameLibrary: steamDashboard.all
    readonly property bool hasSteam: (steamLocal.clients || []).length > 0
    readonly property var steamShortcuts: [
        hasSteam ? { id: "bigpicture", name: i18n("Open Steam Big Picture"), actionLabel: i18n("Open"), icon: "input-gamepad",
            run: () => root.launchSteam("bigpicture") }
            : { id: "install-steam", name: i18n("Install Steam"), actionLabel: i18n("Open Store"), icon: "input-gamepad",
                run: () => root.openSteamStoreInstall() },
        { id: "steam-settings", name: i18n("Steam settings"), icon: "configure",
            run: target => root.openSteamSettings(target) }
    ]

    function steamRequest(args, callback) {
        return helper("steam", args, (code, output) => {
            var result;
            try {
                result = code === 0 ? JSON.parse(output) : { error: true };
            } catch (err) {
                result = { error: true };
            }
            if (callback) {
                callback(result);
            }
        });
    }
    function refreshSteamLocal() {
        if (steamScanning) {
            return;
        }
        steamScanning = true;
        steamRequest(["local"], result => {
            steamScanning = false;
            if (!result.error && JSON.stringify(result) !== JSON.stringify(steamLocal)) {
                steamLocal = result;
            }
        });
    }
    function refreshSteam(force) {
        refreshSteamLocal();
        var now = Date.now();
        if (!steamPublicBusy && (force || now - steamPublicTime > 30 * 60 * 1000)) {
            steamPublicBusy = true;
            steamFeedDeadline.restart();
            var coldStart = !steamPublicTime;
            steamPublicTime = now;
            if (coldStart) {
                steamPublicRequest = steamRequest(["public", "cache"], result => {
                    if (result.rows && !Object.keys(steamPublic).length) {
                        steamPublic = result.rows;
                    }
                    fetchSteamPublic(force);
                });
            } else {
                fetchSteamPublic(force);
            }
        }
        refreshSteamPersonal(force);
    }
    function refreshSteamPersonal(force) {
        var now = Date.now();
        if (!steamPersonalBusy && (force || now - steamPersonalTime > 30 * 60 * 1000)) {
            var revision = steamAccountRevision;
            steamPersonalTime = now;
            steamPersonalBusy = true;
            steamRequest(force ? ["personal", "refresh"] : ["personal"], result => {
                steamPersonalBusy = false;
                if (revision === steamAccountRevision && !result.error
                        && JSON.stringify(result) !== JSON.stringify(steamPersonal)) {
                    steamPersonal = result;
                } else if (revision !== steamAccountRevision && (currentPage === 5 || currentPage === 8)) {
                    refreshSteamPersonal(false);
                }
            });
        }
    }
    function fetchSteamPublic(force) {
        steamPublicRequest = steamRequest(force ? ["public", "refresh"] : ["public"], result => {
            steamFeedDeadline.stop();
            steamPublicRequest = "";
            steamPublicBusy = false;
            steamPublicIssues = result.issues || { helper: "error" };
            if (result.rows) {
                var rows = Object.assign({}, steamPublic, result.rows);
                if (JSON.stringify(rows) !== JSON.stringify(steamPublic)) {
                    steamPublic = rows;
                }
            }
        });
    }
    Timer {
        id: steamFeedDeadline
        interval: 30000
        onTriggered: {
            root.cancelCommand(root.steamPublicRequest);
            root.steamPublicRequest = "";
            root.steamPublicBusy = false;
            root.steamPublicIssues = { helper: "timeout" };
        }
    }
    function loadSteamArtwork(app) {
        steamArtworkNext = app;
        if (steamArtworkBusy || !app?.appid || steamMetadata[app.id]) {
            return;
        }
        steamArtworkBusy = true;
        const localKeys = ["backdrop", "logo", "card", "portrait"].filter(key => {
            var url = app[key] || "";
            return url.startsWith("file:") && (key === "card" || key === "portrait"
                || url.includes("/appcache/librarycache/") || url.includes("_2x."));
        });
        steamRequest(["assets", app.appid].concat(localKeys), result => {
            steamArtworkBusy = false;
            if (steamArtworkNext?.id === app.id) {
                if (!result.error && Object.keys(result).length) {
                    var entries = Object.entries(steamMetadata).slice(-47);
                    var metadata = {};
                    for (var entry of entries) {
                        metadata[entry[0]] = entry[1];
                    }
                    metadata[app.id] = result;
                    steamMetadata = metadata;
                }
            } else {
                loadSteamArtwork(steamArtworkNext);
            }
        });
    }
    function launchSteam(action, app, target) {
        steamLaunchPending = true;
        steamRequest(["launch", action, app?.appid || "", app?.client || ""], result => {
            if (!result.launched) {
                steamLaunchPending = false;
                if ((currentPage === 5 || currentPage === 8) && !actionsPopup.opened) {
                    showGamePopup(i18n("Steam could not be started"), "", [], target || lastFocus);
                }
            }
        });
    }
    function saveGameSettings(update) {
        Plasmoid.configuration.games = JSON.stringify(Object.assign({}, gameSettings, update));
    }
    function editGame(app, add) {
        saveGameSettings(Games.edit(gameSettings, app.id, add));
    }
    function restoreGameTile(id) {
        Qt.callLater(function() {
            if (root.currentPage === 5) {
                gamesPage.focusGame(id);
            }
        });
    }
    function gameActionLabel(app) {
        return app.actionLabel || (app.appid ? (app.installed && app.client || app.storageId && hasSteam ? i18n("Play Game") : i18n("Game Details"))
            : i18n("Launch Application"));
    }
    function activateGame(app, target) {
        if (app.run) {
            app.run(target);
        } else if (app.appid) {
            if (app.installed && app.client) {
                launchSteam("play", app, target);
            } else if (app.storageId && hasSteam) {
                steamLaunchPending = true;
                openApp(app);
            } else {
                openGameActions(app, target);
            }
        } else if (app.executable) {
            steamRequest(["exec", app.executable]);
        } else {
            openApp(app);
        }
    }
    function activateSearchGame(app, target) {
        if (!app.appid) {
            activateGame(app, target);
            return;
        }
        switch (Games.steamAction(app, hasSteam)) {
        case "play": activateGame(app, target); break;
        case "install": launchSteam("install", app, target); break;
        case "store": steamWeb("app", app); break;
        case "setup": openGameActions(app, target, true); break;
        }
    }
    function searchGameLabel(app) {
        if (!app.appid) {
            return gameActionLabel(app);
        }
        switch (Games.steamAction(app, hasSteam)) {
        case "play": return i18n("Play");
        case "install": return i18n("Install");
        case "store": return i18n("Open Steam Store");
        default: return i18n("Steam Store and installation options");
        }
    }
    function gameAction(text, icon, run) {
        return { text, icon, run };
    }
    function showGamePopup(title, description, actions, target) {
        actionsPopup.item = { title, description };
        actionsPopup.actions = actions.length ? actions : [gameAction(i18n("Close"), "dialog-close", () => {})];
        actionsPopup.returnTo = target;
        actionsPopup.open();
    }
    function steamWeb(path, app) {
        Qt.openUrlExternally("https://store.steampowered.com/" + path + "/" + app.appid + "/");
    }
    function openSteamNews(app, target) {
        showGamePopup(i18n("Game News"), "", [
            gameAction(i18n("Open Steam News"), "internet-web-browser", () => steamWeb("news/app", app))
        ], target);
        steamRequest(["news", app.appid], result => {
            if (!actionsPopup.opened || actionsPopup.item?.newsId !== app.appid) {
                return;
            }
            actionsPopup.actions = (result.items || []).map(item => gameAction(item.title, "news-subscribe",
                () => Qt.openUrlExternally(item.url))).concat(actionsPopup.actions);
        });
        actionsPopup.item = Object.assign({}, actionsPopup.item, { newsId: app.appid });
    }
    function openGameActions(app, target, fromSearch) {
        if (app.run) {
            return;
        }
        var canPlay = app.installed && app.client || app.storageId && hasSteam;
        var actions = [];
        if (!app.appid || canPlay) {
            actions.push(gameAction(gameActionLabel(app), app.icon, () => activateGame(app, target)));
        }
        if (app.appid) {
            if (hasSteam && (fromSearch ? Games.steamAction(app, true) === "install" : !app.installed && !app.storageId)) {
                actions.push(gameAction(i18n("Install Game"), "download", () => launchSteam("install", app, target)));
            } else if (fromSearch && !hasSteam) {
                actions.push(gameAction(i18n("Install Steam"), "download", () => openSteamStoreInstall(target)));
            }
            actions.push(gameAction(i18n("Open Steam Store"), "internet-web-browser", () => steamWeb("app", app)));
            actions.push(gameAction(i18n("View Game News"), "news-subscribe", () => openSteamNews(app, target)));
            loadSteamArtwork(app);
        }
        actions.push(gameAction(app.favorite ? i18n("Remove from Favorites") : i18n("Add to Favorites"),
            "favorites", () => {
                saveGameSettings({ favorites: gameSettings.favorites.filter(id => id !== app.id)
                    .concat(app.favorite ? [] : [app.id]) });
                restoreGameTile(app.id);
            }));
        actions.push(gameAction(i18n("Customize name and artwork"), "document-edit", () => {
            steamRequest(["customize", app.name], result => {
                if (result.name) {
                    var custom = Object.assign({}, gameSettings.custom);
                    custom[app.id] = Object.assign({}, custom[app.id], result);
                    saveGameSettings({ custom });
                    restoreGameTile(app.id);
                }
            });
        }));
        if (app.executable || gameSettings.pinned.includes(app.id)) {
            actions.push(gameAction(i18n("Remove Shortcut"), "list-remove", () => {
                saveGameSettings({ pinned: gameSettings.pinned.filter(id => id !== app.id),
                    manual: gameSettings.manual.filter(item => item.id !== app.id) });
                restoreGameTile("");
            }));
        }
        if (!app.appid) {
            var row = steamDashboard.rows.find(row => row.key === (Games.isStreaming(app.id) ? "streaming" : "other"));
            var index = row?.items.findIndex(item => item.id === app.id) ?? -1;
            for (var step of [-1, 1]) {
                if (index >= 0 && index + step >= 0 && index + step < row.items.length) {
                    actions.push(moveGameAction(app, row.items, step));
                }
            }
        }
        actions.push(gameAction(i18n("Hide Game"), "view-hidden", () => {
            editGame(app, false);
            restoreGameTile("");
        }));
        showGamePopup(app.name, "", actions, target);
        actionsPopup.item = Object.assign({}, actionsPopup.item, { gameId: app.id });
    }
    function moveGameAction(app, items, step) {
        return gameAction(step < 0 ? i18n("Move left") : i18n("Move right"), "transform-move", () => {
            saveGameSettings(Games.move(gameSettings, items, app.id, step));
            restoreGameTile(app.id);
        });
    }
    function openSteamStoreInstall(target) {
        if (currentPage === 8) {
            storePage.openCatalogAppFromSearch("com.valvesoftware.Steam", target, (_, card) => {
                if (card?.visible) {
                    card.forceActiveFocus();
                } else if (root.currentPage === 8) {
                    searchPage.focusFirst();
                }
            });
            return;
        }
        currentPage = 7;
        Qt.callLater(() => storePage.openCatalogApp("com.valvesoftware.Steam"));
    }
    function configureSteamRows(target, selectedKey) {
        var order = Array.from(new Set(gameSettings.rowOrder.concat(Games.rowKeys())));
        var actions = order.map(key => gameAction(steamRowTitles[key], gameSettings.hiddenRows.includes(key)
            ? "view-hidden" : "view-visible", () => configureSteamRows(target, key)));
        if (!selectedKey) {
            showGamePopup(i18n("Customize gaming rows"), "", actions, target);
            return;
        }
        var index = order.indexOf(selectedKey);
        var hidden = gameSettings.hiddenRows.includes(selectedKey);
        var edits = [gameAction(hidden ? i18n("Show row") : i18n("Hide row"), "view-visible", () => {
            saveGameSettings({ hiddenRows: gameSettings.hiddenRows.filter(key => key !== selectedKey)
                .concat(hidden ? [] : [selectedKey]) });
            configureSteamRows(target, selectedKey);
        })];
        for (var step of [-1, 1]) {
            if (index + step >= 0 && index + step < order.length) {
                edits.push(gameAction(step < 0 ? i18n("Move up") : i18n("Move down"), "transform-move", () => {
                    var updated = order.slice();
                    updated.splice(index, 1);
                    updated.splice(index + step, 0, selectedKey);
                    saveGameSettings({ rowOrder: updated });
                    configureSteamRows(target, selectedKey);
                }));
            }
        }
        edits.push(gameAction(i18n("Gaming rows"), "go-previous", () => configureSteamRows(target)));
        showGamePopup(steamRowTitles[selectedKey], "", edits, target);
    }
    function openSteamSettings(target, notice) {
        refreshSteamLocal();
        var messages = {
            connected: i18n("Steam account connected."), private: i18n("Steam game details are private or unavailable."),
            unconfigured: i18n("Steam account credentials are optional."), unavailable: i18n("Steam could not be reached."),
            invalid: i18n("Check the Steam ID64 or Web API key."), saved: i18n("Steam account settings saved."),
            cleared: i18n("Steam credentials cleared.")
        };
        var actions = [
            gameAction(i18n("Steam ID64 and API key · Save"), "document-save", () => steamRequest(["save"], result => {
                if (result.status === "saved") {
                    steamAccountRevision++;
                    steamPersonal = {};
                    steamPersonalTime = 0;
                    refreshSteam(false);
                }
                if (result.status !== "cancelled" && target?.visible && !actionsPopup.opened) {
                    openSteamSettings(target, result.status || "unavailable");
                }
            })),
            gameAction(i18n("Test Connection"), "network-connect", () => steamRequest(["test"], result => {
                if (target?.visible && !actionsPopup.opened) {
                    openSteamSettings(target, result.status || "unavailable");
                }
            })),
            gameAction(i18n("Clear Credentials"), "edit-clear", () => steamRequest(["clear"], result => {
                steamAccountRevision++;
                steamPersonal = {};
                steamPersonalTime = 0;
                openSteamSettings(target, result.status || "unavailable");
            })),
            gameAction(i18n("Refresh Library"), "view-refresh", () => {
                scanApps();
                refreshSteam(true);
            }),
            gameAction(i18n("Customize gaming rows"), "configure", () => configureSteamRows(target)),
            gameAction(i18n("Add executable"), "list-add", () => steamRequest(["shortcut"], result => {
                if (result.id) {
                    saveGameSettings({ manual: gameSettings.manual.filter(app => app.id !== result.id).concat([result]),
                        hidden: gameSettings.hidden.filter(id => id !== result.id) });
                    restoreGameTile(result.id);
                }
            })),
            gameAction(i18n("Show hidden games"), "view-visible", () => {
                saveGameSettings({ hidden: [] });
                restoreGameTile("");
            })
        ];
        showGamePopup(i18n("Steam"), messages[notice] || "", actions, target);
        actionsPopup.item = Object.assign({}, actionsPopup.item, { steamStatus: true });
    }
    // Live tab keeps every detected media app, even ones removed from Home
    readonly property var liveApps: curatedApps.filter(a => Catalog.isLive(a))
    readonly property var playerAndMusicApps: curatedApps.filter(a => !Catalog.isLive(a))
    function appByKey(key) {
        return curatedApps.find(c => c.key === key) ?? null;
    }

    // Where "Top picks" / hero titles open (Catalog.players order)
    readonly property var playerApps: Catalog.players.map(k => appByKey(k)).filter(a => a)
    readonly property var defaultPlayer: Catalog.preferredPlayer(playerApps, Plasmoid.configuration.moviePlayer)
    function titlePlayer(item) {
        return item.type === "series" || item.type === "tv"
            ? Catalog.preferredPlayer(playerApps, Plasmoid.configuration.seriesPlayer) : defaultPlayer;
    }

    function chooseSetting(title, options, key, returnTo) {
        showSettingChoices(title, options, Plasmoid.configuration[key],
            value => { Plasmoid.configuration[key] = value; }, returnTo);
    }

    function showSettingChoices(title, options, selected, onSelected, returnTo) {
        actionsPopup.item = { title: title };
        actionsPopup.actions = options.map(option => ({
            text: option.name,
            icon: selected === option.key ? "dialog-ok-apply" : option.icon,
            run: () => onSelected(option.key)
        }));
        actionsPopup.returnTo = returnTo;
        actionsPopup.open();
    }

    function chooseTitlePlayer(movie, returnTo) {
        chooseSetting(movie ? i18n("Movie player") : i18n("Series player"),
            [{ key: "automatic", name: i18n("Automatic"), icon: "view-refresh" }].concat(playerApps),
            movie ? "moviePlayer" : "seriesPlayer", returnTo);
    }
    readonly property var browserVideoApp: ({ key: "browser", name: i18n("Default Browser"), icon: "internet-web-browser" })
    property bool youtubePersonalized: false

    readonly property var videoApps: Catalog.videoDesktopAdapters.map(key => appByKey(key)).filter(app =>
        app && ((app.path && app.takesUri) || (app.key === "vacuumtube"
            && app.id === "rocks.shy.VacuumTube"))).concat([browserVideoApp])
    readonly property var videoApp: Catalog.preferredPlayer(videoApps, Plasmoid.configuration.youtubePlayer)

    function youtubeSettings(action, callback) {
        run('python3 -I "${XDG_DATA_HOME:-$HOME/.local/share}/fedoratv/scripts/fedoratv-youtube.py" '
            + q(action), (code, output) => {
            var result;
            try {
                result = code === 0 ? JSON.parse(output) : { code: "helper" };
            } catch (err) {
                result = { code: "helper" };
            }
            if (result.enabled !== undefined) {
                root.youtubePersonalized = result.enabled;
            }
            if (result.changed) {
                root.refreshFeed();
            }
            if (callback) {
                callback(result);
            }
        });
    }

    function chooseVideoPlayer(returnTo) {
        const freeTube = appByKey("freetube");
        const otherApps = videoApps.filter(app => !["freetube", "browser"].includes(app.key));
        chooseSetting(i18n("YouTube player"), [
            { key: "automatic", name: i18n("Automatic"), icon: "view-refresh" },
            { key: "freetube", name: "FreeTube", icon: freeTube ? freeTube.icon : "video-x-generic" },
            browserVideoApp
        ].concat(otherApps), "youtubePlayer", returnTo);
    }

    // Open an app; with `url`, hand it the URL / deep link (needs the .desktop path)
    function openApp(app, url) {
        if (!app || pendingTitleLaunch) {
            return;
        }
        if ((url || app.scanOnly) && app.path) {
            Bigscreen.NavigationSoundEffects.playClickedSound();
            Bigscreen.NavigationRumble.playConfirmRumble();
            Plasmoid.showAppLaunchScreen(app.name, app.icon);
            run("gio launch " + q(app.path) + (url ? " " + q(url) : ""));
        } else {
            launchApp(app.storageId, app.name, app.icon);
        }
    }

    function storeRequest(args, callback) {
        const helper = 'python3 -I "${XDG_DATA_HOME:-$HOME/.local/share}/fedoratv/scripts/fedoratv-store.py"';
        run(helper + " " + args.map(q).join(" "), (code, output) => {
            var payload;
            try {
                payload = code === 0 ? JSON.parse(output) : { error: i18n("The Store helper failed.") };
            } catch (err) {
                payload = { error: i18n("The Store helper returned an invalid response.") };
            }
            callback(payload);
        });
    }

    function openStoreApp(app) {
        if (app.ref) {
            if (pendingTitleLaunch) {
                return;
            }
            Plasmoid.showAppLaunchScreen(app.name, app.desktop?.icon || "application-x-executable");
            run("flatpak run " + (app.scope === "user" ? "--user " : "--system ") + q(app.ref));
        } else if (app.desktop) {
            openApp(app.desktop);
        } else if (app.url) {
            run("gio open " + q(app.url));
        }
    }

    function refreshAfterStore(job) {
        const removed = job.operation === "uninstall" && job.status === "completed" ? job.appId : "";
        const previous = installedApps.find(app => app.id === removed);
        scanApps(() => {
            refreshSteamLocal();
            if (!removed || scannedApps.some(app => app.id === removed)) {
                return;
            }
            var stale = removedStoreIds.includes(removed);
            if (!stale) {
                removedStoreIds = removedStoreIds.concat([removed]);
            }
            Plasmoid.configuration.pinnedApps = JSON.stringify(pinnedIds.filter(id => id !== removed));
            saveGameSettings({
                pinned: gameSettings.pinned.filter(id => id !== removed),
                hidden: gameSettings.hidden.filter(id => id !== removed),
                order: gameSettings.order.filter(id => id !== removed)
            });
            var key = previous?.key || removed;
            if (!curatedApps.some(app => app.id !== removed && app.key === key)) {
                for (var setting of ["moviePlayer", "seriesPlayer", "youtubePlayer"]) {
                    if (Plasmoid.configuration[setting] === key) {
                        Plasmoid.configuration[setting] = "automatic";
                    }
                }
            }
        });
    }

    // ---- Live feeds (fedoratv-feed.py -> ~/.cache/fedoratv/feed.json) -----------
    property var heroFeed: []
    property var topPicks: []
    property var feedRows: []           // [{ id, title, kind: "title"|"video", items }]
    property string lastFeedText: ""

    function loadFeed() {
        run('cat "${XDG_CACHE_HOME:-$HOME/.cache}/fedoratv/feed.json"', (code, out) => {
            if (code === 0) {
                root.applyFeed(out);
            }
        });
    }
    Timer {     // re-read the cache every 5 minutes (the helper refreshes it hourly)
        interval: 5 * 60 * 1000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: root.loadFeed()
    }
    function refreshFeed() {
        run("systemctl --user start --no-block fedoratv-feed.service");
        feedRetry.restart();
    }
    Component.onCompleted: {
        // Ask for fresh feeds now; the cached copy shows meanwhile
        refreshFeed();
        loadHistory();
        youtubeSettings("status");
    }
    Timer {     // pick up the refresh started above
        id: feedRetry
        interval: 45000
        onTriggered: root.loadFeed()
    }

    function fileUrl(path) {
        return path ? "file://" + path.split("/").map(segment => encodeURIComponent(segment)).join("/") : "";
    }
    function toTitle(i) {
        return {
            kind: "title",
            id: i.id,
            type: i.type,
            imdbId: i.imdbId || "",
            tmdbId: i.tmdbId || "",
            title: i.title,
            tag: [i.category, i.year].filter(Boolean).join("  ·  "),
            synopsis: (i.label || "Trending") + "  |  " + (i.overview || ""),
            backdrop: root.fileUrl(i.backdrop),
            logo: root.fileUrl(i.logo),
            card: root.fileUrl(i.card),
            deeplink: i.deeplink || ""
        };
    }
    function toVideo(v) {
        return { kind: "video", id: v.id, title: v.title, channel: v.channel || "", card: root.fileUrl(v.card), url: v.url };
    }
    function applyFeed(text) {
        if (text === lastFeedText) {
            return;
        }
        lastFeedText = text;
        try {
            const feed = JSON.parse(text);
            heroFeed = (feed.hero || []).filter(i => i.title && i.backdrop).map(toTitle);
            topPicks = (feed.picks || []).filter(i => i.title && i.card).map(toTitle);
            feedRows = (feed.rows || []).map(r => ({
                id: r.id,
                title: r.title,
                kind: r.kind,
                source: r.source,
                items: (r.items || []).filter(i => i.card).map(r.kind === "video" ? toVideo : toTitle)
            })).filter(r => r.items.length > 0);
            console.info("fedoratv: feed loaded: hero", heroFeed.length, "picks", topPicks.length,
                         "rows", feedRows.map(r => r.title).join(", "));
        } catch (e) {
            console.warn("fedoratv: could not parse feed cache:", e);
        }
    }

    // Hero: trending titles; with no feed yet, the installed media apps
    readonly property var heroItems: heroFeed.length > 0
        ? heroFeed
        : yourApps.slice(0, 5).map(a => ({
            kind: "app",
            id: a.id,
            key: a.key,
            app: a,
            title: a.name,
            tag: a.tag,
            synopsis: a.tagline,
            icon: a.icon,
            backdrop: ""
        }))

    readonly property var homeSettings: Home.settings(Plasmoid.configuration.homeLayout)
    readonly property var homeRows: [
        { id: "picks", title: i18n("Top picks for you"), items: topPicks },
        { id: "continue", title: i18n("Continue Watching"), items: continueItems },
        { id: "apps", title: i18n("Your apps"), kind: "apps", items: yourApps }
    ].concat(feedRows.some(row => row.id === "youtube") ? feedRows
        : [{ id: "youtube", title: i18n("YouTube"), kind: "video", items: [] }].concat(feedRows))
    readonly property var configuredRows: Home.ordered(homeRows, homeSettings.order)
    readonly property var visibleHomeRows: configuredRows.filter(row => !hiddenHome(row.id) && row.items.length
        && (row.id !== "apps" || Plasmoid.configuration.showApplications)
        && (row.id !== "youtube" || row.source !== "personalized" || youtubePersonalized))

    function hiddenHome(id) {
        return homeSettings.hidden.includes(id);
    }

    function toggleHome(id) {
        const settings = Home.settings(Plasmoid.configuration.homeLayout);
        settings.hidden = settings.hidden.includes(id) ? settings.hidden.filter(key => key !== id)
            : settings.hidden.concat([id]);
        Plasmoid.configuration.homeLayout = JSON.stringify(settings);
    }

    function moveHome(id, step) {
        const settings = Home.settings(Plasmoid.configuration.homeLayout);
        const order = configuredRows.map(row => row.id);
        const index = order.indexOf(id);
        if (index < 0 || index + step < 0 || index + step >= order.length) {
            return;
        }
        order.splice(index, 1);
        order.splice(index + step, 0, id);
        settings.order = order.concat(settings.order.filter(key => !order.includes(key)));
        Plasmoid.configuration.homeLayout = JSON.stringify(settings);
    }

    property var playbackHistory: []
    property int historySequence: 0
    property string lastHistoryText: ""
    readonly property var xflowlab: appByKey("xflowlab")
    readonly property var continueItems: {
        if (!xflowlab) {
            return [];
        }
        const removed = Home.settings(Plasmoid.configuration.removedPlayback).hidden;
        return playbackHistory.filter(item => !removed.includes(JSON.stringify([item.id, item.updated])));
    }

    function loadHistory() {
        const sequence = ++historySequence;
        helper("history", [], (code, out) => {
            if (sequence === root.historySequence && code === 0 && out !== root.lastHistoryText) {
                root.playbackHistory = JSON.parse(out);
                root.lastHistoryText = out;
            }
        });
    }

    Timer {
        interval: 30000
        repeat: true
        running: root.activeFocus && root.currentPage === 0
        onTriggered: root.loadHistory()
    }

    Timer {
        id: historyRetry
        interval: 1500
        onTriggered: root.loadHistory()
    }

    function playbackDetails(item) {
        return [item.episode, i18n("%1 min left", item.remaining)].filter(Boolean).join("  ·  ");
    }

    function playbackActions(item, returnTo) {
        actionsPopup.item = item;
        actionsPopup.returnTo = returnTo;
        actionsPopup.actions = [
            { text: i18n("Resume"), icon: "media-playback-start", run: () => root.launchTitle(root.xflowlab, item.resume) },
            { text: i18n("Start Over"), icon: "media-seek-backward", run: () => root.launchTitle(root.xflowlab, item.restart) },
            { text: i18n("Remove from Continue Watching"), icon: "list-remove", run: () => {
                var removed = Home.settings(Plasmoid.configuration.removedPlayback).hidden;
                removed = removed.filter(key => JSON.parse(key)[0] !== item.id);
                removed.push(JSON.stringify([item.id, item.updated]));
                Plasmoid.configuration.removedPlayback = JSON.stringify({ hidden: removed });
            } }
        ];
        actionsPopup.open();
    }

    function helper(name, args, callback) {
        return run('python3 "${XDG_DATA_HOME:-$HOME/.local/share}/fedoratv/scripts/fedoratv-' + name
            + '.py" ' + args.map(q).join(" "), callback);
    }

    function activate(item, returnTo) {
        if (item.kind === "app") {
            openApp(item.app);
        } else if (item.kind === "video") {
            playVideo(item, returnTo);
        } else {
            playTitle(item, returnTo);
        }
    }
    function playTitle(item, returnTo) {
        const p = titlePlayer(item);
        if (!p) {
            openActions(item, returnTo);
        } else {
            openTitle(p, item);
        }
    }
    function openTitle(app, item) {
        const url = Catalog.titleLink(app, item);
        if (app.key === "xflowlab" && url) {
            launchTitle(app, url);
        } else {
            openApp(app, url);
        }
    }

    // This overlay lives in the homescreen, so it cannot take compositor focus
    // away from a window which is being raised by the URI handler.
    property var pendingTitleLaunch: null
    property Item titleLaunchReturnFocus: null

    function launchTitle(app, url) {
        if (!app || pendingTitleLaunch) {
            return;
        }
        const launch = {
            app: app,
            appId: Catalog.normaliseId(app.storageId).toLowerCase(),
            dispatched: false,
            activationRequested: false
        };
        titleLaunchReturnFocus = lastFocus;
        pendingTitleLaunch = launch;
        titleLaunchTimeout.start();
        titleLaunchOverlay.forceActiveFocus();
        Bigscreen.NavigationSoundEffects.playClickedSound();
        Bigscreen.NavigationRumble.playConfirmRumble();
        run("gio open " + q(url), code => {
            if (root.pendingTitleLaunch !== launch) {
                return;
            }
            if (code !== 0) {
                console.warn("fedoratv: xFlowLab title dispatch failed");
                root.finishTitleLaunch();
                return;
            }
            launch.dispatched = true;
            root.updateTitleLaunch();
        });
    }

    function updateTitleLaunch() {
        const launch = pendingTitleLaunch;
        if (!launch || !launch.dispatched) {
            return;
        }
        let candidate = null;
        for (let row = 0; row < titleTasks.count; ++row) {
            const index = titleTasks.makeModelIndex(row);
            const id = Catalog.normaliseId(titleTasks.data(index, TaskManager.AbstractTasksModel.AppId)).toLowerCase();
            if (!id || id !== launch.appId || !titleTasks.data(index, TaskManager.AbstractTasksModel.IsWindow)) {
                continue;
            }
            if (titleTasks.data(index, TaskManager.AbstractTasksModel.IsActive)
                    && !titleTasks.data(index, TaskManager.AbstractTasksModel.IsMinimized)) {
                finishTitleLaunch();
                return;
            }
            if (!candidate) {
                candidate = index;
            }
        }
        if (candidate && !launch.activationRequested) {
            launch.activationRequested = true;
            titleTasks.requestActivate(candidate);
        }
    }

    function finishTitleLaunch() {
        if (!pendingTitleLaunch) {
            return;
        }
        titleLaunchTimeout.stop();
        const item = titleLaunchReturnFocus;
        titleLaunchReturnFocus = null;
        pendingTitleLaunch = null;
        if (item && item.visible) {
            item.forceActiveFocus();
        } else {
            restoreFocus();
        }
    }

    TaskManager.TasksModel {
        id: titleTasks
        groupMode: TaskManager.TasksModel.GroupDisabled
        filterByVirtualDesktop: false
        filterByActivity: false
        filterByScreen: false
        filterHidden: false
        onCountChanged: root.updateTitleLaunch()
        onDataChanged: root.updateTitleLaunch()
        onActiveTaskChanged: root.updateTitleLaunch()
    }

    Timer {
        id: titleLaunchTimeout
        interval: 8000
        onTriggered: {
            console.warn("fedoratv: timed out waiting for xFlowLab window activation");
            root.finishTitleLaunch();
        }
    }

    Connections {
        target: Shortcuts
        function onToggleHomeScreen() {
            root.finishTitleLaunch();
            root.loadHistory();
            historyRetry.restart();
        }
    }

    FocusScope {
        id: titleLaunchOverlay
        anchors.fill: parent
        z: 10
        visible: root.pendingTitleLaunch !== null

        Bigscreen.BackHandler.enabled: visible
        Bigscreen.BackHandler.onActivated: root.finishTitleLaunch()
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Home || event.key === Qt.Key_HomePage
                    || event.key === Qt.Key_Back || event.key === Qt.Key_Escape) {
                root.finishTitleLaunch();
            }
            event.accepted = true;
        }

        Rectangle {
            anchors.fill: parent
            color: root.pageColor
        }
        MouseArea {
            anchors.fill: parent
        }
        ColumnLayout {
            anchors.centerIn: parent
            spacing: Kirigami.Units.largeSpacing
            Kirigami.Icon {
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: Kirigami.Units.iconSizes.enormous
                Layout.preferredHeight: Layout.preferredWidth
                source: root.pendingTitleLaunch ? root.pendingTitleLaunch.app.icon : ""
            }
            QQC2.Label {
                Layout.alignment: Qt.AlignHCenter
                text: root.pendingTitleLaunch ? i18n("Opening %1…", root.pendingTitleLaunch.app.name) : ""
            }
            QQC2.BusyIndicator {
                Layout.alignment: Qt.AlignHCenter
                running: titleLaunchOverlay.visible
            }
        }
    }
    function openVideo(app, item) {
        const url = Catalog.youtubeLink(item);
        if (!url || pendingTitleLaunch) {
            return;
        }
        if (app.key === "browser") {
            run("gio open " + q(url));
        } else {
            const fallback = code => {
                if (code !== 0 && !root.pendingTitleLaunch) {
                    root.openVideo(root.browserVideoApp, item);
                }
            };
            if (app.key === "vacuumtube" && app.id === "rocks.shy.VacuumTube") {
                run("flatpak run rocks.shy.VacuumTube -- --deeplink " + q(url), fallback);
            } else {
                run("gio launch " + q(app.path) + " " + q(url), fallback);
            }
        }
    }

    function playVideo(item, returnTo) {
        openVideo(videoApp, item);
    }

    // ---- Watchlist (applet KConfig: plasma-org.kde.plasma.desktop-appletsrc) ------
    readonly property var watchlist: {
        try {
            const w = JSON.parse(Plasmoid.configuration.watchlist || "[]");
            return Array.isArray(w) ? w : [];
        } catch (e) {
            return [];
        }
    }
    function inWatchlist(item) {
        return watchlist.some(w => w.id === item.id);
    }
    function toggleWatchlist(item) {
        let w = watchlist.slice();
        if (inWatchlist(item)) {
            w = w.filter(x => x.id !== item.id);
        } else {
            w.unshift({ kind: "title", id: item.id, type: item.type, imdbId: item.imdbId, tmdbId: item.tmdbId,
                        title: item.title, tag: item.tag,
                        synopsis: item.synopsis, card: item.card, deeplink: item.deeplink });
        }
        Plasmoid.configuration.watchlist = JSON.stringify(w.slice(0, 50));
    }

    // ---- Actions menu (Menu key / long press on a title or video) ------------------
    function openActions(item, returnTo) {
        if (item && item.kind === "app") {
            openAppActions(item.app, returnTo);
            return;
        }
        if (!item) {
            return;
        }
        const acts = [];
        if (item.kind === "video") {
            for (const a of videoApps) {
                acts.push({ text: i18n("Play in %1", a.name), icon: a.icon, run: () => root.openVideo(a, item) });
            }
        } else {
            for (const p of playerApps) {
                const deep = Catalog.titleLink(p, item);
                acts.push({ text: deep ? i18n("Open in %1", p.name) : i18n("Launch %1", p.name), icon: p.icon,
                            run: () => root.openTitle(p, item) });
            }
            if (playerApps.length === 0) {
                acts.push({ text: i18n("Install Stremio, Nuvio, xFlowLab, Kodi… to watch"),
                            icon: "dialog-information", run: () => {} });
            }
            const saved = inWatchlist(item);
            acts.push({ text: saved ? i18n("Remove from Watchlist") : i18n("Add to Watchlist"),
                        icon: saved ? "list-remove" : "list-add", run: () => root.toggleWatchlist(item) });
        }
        actionsPopup.item = item;
        actionsPopup.actions = acts;
        actionsPopup.returnTo = returnTo;
        Bigscreen.NavigationSoundEffects.playClickedSound();
        actionsPopup.open();
    }

    // Menu on an app tile: open it, or add it to / remove it from "Your apps"
    function openAppActions(app, returnTo) {
        if (!app || !app.storageId) {
            return;
        }
        const acts = [{ text: i18n("Open %1", app.name), icon: app.icon, run: () => root.openApp(app) }];
        if (inYourApps(app)) {
            acts.push({ text: i18n("Remove from Your apps"), icon: "list-remove", run: () => root.removeFromYourApps(app) });
        } else {
            acts.push({ text: i18n("Add to Your apps"), icon: "list-add", run: () => root.addToYourApps(app) });
        }
        const added = gameLibrary.some(game => game.id === app.id);
        acts.push({ text: added ? i18n("Remove from Steam tab") : i18n("Add to Steam tab"),
            icon: added ? "list-remove" : "list-add", run: () => root.editGame(app, !added) });
        actionsPopup.item = { title: app.name };
        actionsPopup.actions = acts;
        actionsPopup.returnTo = returnTo;
        Bigscreen.NavigationSoundEffects.playClickedSound();
        actionsPopup.open();
    }

    // ---- Card delegates -------------------------------------------------------
    Component {
        id: appCard   // application model rows
        GtvCard {
            required property var model
            required property int index
            cardWidth: root.cardW
            cardHeight: root.cardH
            text: model.ApplicationNameRole ?? ""
            subtitle: model.ApplicationCommentRole ?? ""
            iconSource: model.ApplicationIconRole ?? ""
            onActivated: root.launchApp(model.ApplicationStorageIdRole, text, iconSource)
        }
    }
    Component {
        id: curatedCard   // installed media apps (Live tab)
        GtvCard {
            id: liveTile
            required property var modelData
            required property int index
            cardWidth: root.cardW
            cardHeight: root.cardH
            glass: true
            menuOnHold: true
            text: modelData.name
            subtitle: modelData.tagline
            iconSource: modelData.icon
            onActivated: root.openApp(modelData)
            onMenuRequested: root.openAppActions(modelData, liveTile)
        }
    }
    Component {
        id: circleCard   // "Your apps"
        GtvAppCircle {
            id: circleTile
            required property var modelData
            required property int index
            diameter: root.circleD
            text: modelData.name
            iconSource: modelData.icon
            onPointerSelected: {
                const view = ListView.view;
                if (view) view.currentIndex = index;
            }
            onActivated: root.openApp(modelData)
            onMenuRequested: root.openAppActions(modelData, circleTile)
        }
    }
    Component {
        id: posterCard   // movies / series (Top picks, addon rows, Watchlist)
        GtvPosterCard {
            id: poster
            required property var modelData
            required property int index
            cardWidth: root.posterW
            title: modelData.title
            artSource: modelData.card
            badgeIcon: modelData.kind === "continue" ? root.xflowlab?.icon : (root.titlePlayer(modelData)?.icon ?? "")
            subtitle: modelData.kind === "continue" ? root.playbackDetails(modelData) : (modelData.resultDetail || "")
            progress: modelData.kind === "continue" ? modelData.progress : -1
            menuOnHold: modelData.kind === "continue"
            onActivated: {
                if (modelData.kind === "continue") {
                    root.launchTitle(root.xflowlab, modelData.resume);
                } else {
                    root.playTitle(modelData, poster);
                }
            }
            onMenuRequested: {
                if (modelData.kind === "continue") {
                    root.playbackActions(modelData, poster);
                } else {
                    root.openActions(modelData, poster);
                }
            }
            onHoveredChanged: {
                const row = homePage.sections.find(section => section.listView === poster.ListView.view);
                if (row && row.previewEnabled) {
                    row.hoverIndex = hovered ? index : (row.hoverIndex === index ? -1 : row.hoverIndex);
                }
            }
        }
    }
    Component {
        id: videoCard   // YouTube
        GtvPosterCard {
            id: video
            required property var modelData
            required property int index
            cardWidth: root.posterW
            title: modelData.title + (modelData.channel ? "  ·  " + modelData.channel : "") + (modelData.duration ? "  ·  " + modelData.duration : "")
            artSource: modelData.card
            badgeIcon: root.videoApp ? root.videoApp.icon : ""
            onActivated: root.playVideo(modelData, video)
            onMenuRequested: root.openActions(modelData, video)
        }
    }
    Component {
        id: searchAppCard
        GtvCard {
            id: searchTile
            required property var modelData
            required property int index
            cardWidth: root.posterW
            cardHeight: Math.round(root.posterW * 9 / 16)
            text: modelData.name
            subtitle: modelData.summary || modelData.tagline || ""
            statusLine: modelData.uid ? storePage.badge(modelData) + " · " + storePage.normalSource(modelData)
                : modelData.dashboard ? root.searchGameLabel(modelData) : ""
            iconSource: modelData.uid ? storePage.appIcon(modelData) : modelData.icon
            artworkSource: modelData.dashboard ? (root.fileUrl(modelData.artwork)
                || root.steamMetadata[modelData.id]?.card || Games.artwork(modelData, "card")) : modelData.artwork || ""
            menuOnHold: !!(modelData.dashboard || modelData.uid)

            function details() {
                storePage.showDetails(modelData, searchTile, -1, searchPage.restoreStoreFocus);
            }

            onActivated: {
                if (modelData.dashboard) {
                    root.activateSearchGame(modelData, searchTile);
                } else if (modelData.uid) {
                    details();
                } else {
                    root.openApp(modelData);
                }
            }
            onMenuRequested: {
                if (modelData.dashboard) {
                    root.openGameActions(modelData, searchTile, true);
                } else if (modelData.uid) {
                    details();
                } else {
                    root.openAppActions(modelData, searchTile);
                }
            }
        }
    }
    readonly property real posterRowHeight: Math.round(posterW * 9 / 16) * 1.04 + 64 * u

    // ---- Background ---------------------------------------------------------
    Rectangle {
        anchors.fill: parent
        color: root.pageColor
    }

    // ---- Pages ----------------------------------------------------------------
    StackLayout {
        id: pages
        anchors.fill: parent
        currentIndex: root.currentPage

        // ===== Home =====
        FocusScope {
            id: homePage
            ListModel { id: homeRowOrder }

            // Keep surviving row delegates and their focus when a row is inserted.
            function reconcileRows() {
                const keys = root.visibleHomeRows.map(row => row.id);
                for (let i = homeRowOrder.count - 1; i >= 0; --i) {
                    if (!keys.includes(homeRowOrder.get(i).rowKey)) {
                        homeRowOrder.remove(i);
                    }
                }
                for (let i = 0; i < keys.length; ++i) {
                    let existing = i;
                    while (existing < homeRowOrder.count && homeRowOrder.get(existing).rowKey !== keys[i]) {
                        ++existing;
                    }
                    if (existing === homeRowOrder.count) {
                        homeRowOrder.insert(i, { rowKey: keys[i] });
                    } else if (existing !== i) {
                        homeRowOrder.move(existing, i, 1);
                    }
                }
            }

            Component.onCompleted: reconcileRows()
            Connections {
                target: root
                function onVisibleHomeRowsChanged() { homePage.reconcileRows(); }
            }

            readonly property var previewRow: {
                if (root.currentPage !== 0 || root.hiddenHome("previews") || !root.activeFocus) {
                    return null;
                }
                return sections.find(row => row.previewEnabled && row.hoverIndex >= 0)
                    || sections.find(row => row.previewEnabled && row.activeFocus) || null;
            }
            readonly property var sections: {
                const s = [hero];
                for (let i = 0; i < feedRepeater.count; ++i) {
                    const r = feedRepeater.itemAt(i);
                    if (r) {
                        s.push(r);
                    }
                }
                return s;
            }
            function focusFirst() { return root.moveFocus(sections, null, 1) && !root.tabBarHasFocus(); }

            Flickable {
                id: homeFlick
                anchors.fill: parent
                contentWidth: width
                contentHeight: homeCol.implicitHeight + 60 * root.u
                boundsBehavior: Flickable.StopAtBounds
                interactive: contentHeight > height

                ColumnLayout {
                    id: homeCol
                    width: homeFlick.width
                    spacing: 18 * root.u

                    // Full-bleed hero, behind the nav bar
                    GtvHero {
                        id: hero
                        Layout.preferredHeight: root.heroH
                        sideMargin: root.sideMargin
                        overlap: root.heroOverlap
                        items: root.hiddenHome("hero") ? [] : root.heroItems
                        previewItems: homePage.previewRow ? homePage.previewRow.model : []
                        previewIndex: homePage.previewRow ? homePage.previewRow.previewIndex : -1
                        previewDetails: item => item.kind === "continue" ? root.playbackDetails(item)
                            + "  ·  " + i18n("%1% watched", Math.floor(item.progress * 100)) : ""
                        onLaunchRequested: (item) => root.activate(item, hero)
                        onMenuRequested: (item) => root.openActions(item, hero)
                        onNavigateUp: root.moveFocus(homePage.sections, hero, -1)
                        onNavigateDown: root.moveFocus(homePage.sections, hero, 1)
                        onGotFocus: root.ensureVisible(homeFlick, hero, 0)
                    }
                    Repeater {
                        id: feedRepeater
                        model: homeRowOrder
                        delegate: GtvRow {
                            id: feedRow
                            required property string rowKey
                            readonly property var modelData: root.visibleHomeRows.find(row => row.id === rowKey)
                                || { title: "", items: [] }
                            required property int index
                            readonly property bool circles: modelData.kind === "apps"
                            Layout.topMargin: index !== 0 ? 0 : !hero.visible ? root.contentTop
                                : rowKey === "picks" || rowKey === "continue" || root.homeSettings.order.length
                                    || root.hiddenHome("picks") ? -root.heroOverlap : 0
                            title: modelData.title
                            sideMargin: root.sideMargin
                            cardWidth: circles ? root.circleD * 1.12 + 8 * root.u : root.posterW
                            cardHeight: circles ? root.circleD : Math.round(root.posterW * 9 / 16)
                            itemSpacing: circles ? 34 * root.u : root.posterSpacing
                            viewHeight: circles ? root.circleD * 2.06 + 58 * root.u : root.posterRowHeight
                            model: modelData.items
                            delegate: circles ? circleCard : modelData.kind === "video" ? videoCard : posterCard
                            previewEnabled: rowKey === "picks" || rowKey === "continue"
                            onNavigateUp: root.moveFocus(homePage.sections, feedRow, -1)
                            onNavigateDown: root.moveFocus(homePage.sections, feedRow, 1)
                            onGotFocus: root.ensureVisible(homeFlick, feedRow, root.contentTop)
                        }
                    }
                }
            }
        }

        // ===== Live =====
        FocusScope {
            id: livePage
            readonly property var sections: [liveRow, watchRow]
            function focusFirst() { return root.moveFocus(sections, null, 1) && !root.tabBarHasFocus(); }

            QQC2.Label {
                anchors.centerIn: parent
                visible: liveRow.count + watchRow.count === 0
                text: i18n("No live TV or streaming apps installed yet")
                color: "#9aa0a6"
                font.pixelSize: 28 * root.u
            }

            Flickable {
                id: liveFlick
                anchors {
                    fill: parent
                    topMargin: root.contentTop
                }
                clip: true
                contentWidth: width
                contentHeight: liveCol.implicitHeight + 120 * root.u
                boundsBehavior: Flickable.StopAtBounds

                ColumnLayout {
                    id: liveCol
                    width: liveFlick.width
                    spacing: 20 * root.u

                    GtvRow {
                        id: liveRow
                        title: i18n("Live TV & streaming")
                        sideMargin: root.sideMargin
                        cardWidth: root.cardW
                        cardHeight: root.cardH
                        model: root.liveApps
                        delegate: curatedCard
                        onNavigateUp: root.moveFocus(livePage.sections, liveRow, -1)
                        onNavigateDown: root.moveFocus(livePage.sections, liveRow, 1)
                        onGotFocus: root.ensureVisible(liveFlick, liveRow, 0)
                    }
                    GtvRow {
                        id: watchRow
                        title: i18n("Players & music")
                        sideMargin: root.sideMargin
                        cardWidth: root.cardW
                        cardHeight: root.cardH
                        model: root.playerAndMusicApps
                        delegate: curatedCard
                        onNavigateUp: root.moveFocus(livePage.sections, watchRow, -1)
                        onNavigateDown: root.moveFocus(livePage.sections, watchRow, 1)
                        onGotFocus: root.ensureVisible(liveFlick, watchRow, 0)
                    }
                }
            }
        }

        // ===== Apps (full grid: every installed app) =====
        FocusScope {
            id: appsPage
            function focusFirst() {
                if (appsGrid.count === 0) {
                    return false;
                }
                appsGrid.forceActiveFocus();
                return true;
            }

            QQC2.Label {
                anchors.centerIn: parent
                visible: appsGrid.count === 0
                text: i18n("No applications found")
                color: "#9aa0a6"
                font.pixelSize: 28 * root.u
            }

            GridView {
                id: appsGrid
                // Center each card in its cell so the focus scale has room at
                // both viewport edges, while keeping the original card positions.
                readonly property real tileGap: 36 * root.u
                anchors {
                    fill: parent
                    topMargin: root.contentTop
                    leftMargin: root.sideMargin - appsGrid.tileGap / 2
                    rightMargin: root.sideMargin - appsGrid.tileGap / 2
                }
                clip: true
                readonly property int columns: Math.max(3, Math.floor(width / (root.cardW + tileGap)))
                readonly property real tileW: cellWidth - tileGap
                cellWidth: width / columns
                cellHeight: tileW * 0.5625 * 1.04 + 92 * root.u
                topMargin: 8 * root.u
                bottomMargin: 80 * root.u
                model: root.drawerApps
                focus: true
                keyNavigationEnabled: false
                highlightRangeMode: GridView.ApplyRange
                preferredHighlightBegin: 0
                preferredHighlightEnd: height - cellHeight
                highlightMoveDuration: 220

                delegate: GtvCard {
                    id: gridTile
                    required property var modelData
                    required property int index
                    cardWidth: appsGrid.tileW
                    cardHeight: appsGrid.tileW * 0.5625
                    transform: Translate { x: appsGrid.tileGap / 2 }
                    hoverHighlighted: gridHover.hovered
                    menuOnHold: true
                    text: modelData.name
                    subtitle: modelData.comment
                    iconSource: modelData.icon
                    onPointerSelected: appsGrid.currentIndex = index
                    onActivated: root.openApp(modelData)
                    onMenuRequested: root.openAppActions(modelData, gridTile)

                    HoverHandler { id: gridHover }
                }

                Keys.onUpPressed: (event) => {
                    if (currentIndex < columns) {
                        root.focusTabBar();
                    } else {
                        Bigscreen.NavigationSoundEffects.playMovingSound();
                        moveCurrentIndexUp();
                    }
                    event.accepted = true;
                }
                Keys.onDownPressed: (event) => {
                    if (currentIndex + columns < count) {
                        Bigscreen.NavigationSoundEffects.playMovingSound();
                        moveCurrentIndexDown();
                    } else if (Math.floor(currentIndex / columns) < Math.floor((count - 1) / columns)) {
                        // Partial last row: jump to its last item
                        Bigscreen.NavigationSoundEffects.playMovingSound();
                        currentIndex = count - 1;
                    }
                    event.accepted = true;
                }
                Keys.onLeftPressed: (event) => {
                    if (currentIndex % columns > 0) {
                        Bigscreen.NavigationSoundEffects.playMovingSound();
                        moveCurrentIndexLeft();
                    }
                    event.accepted = true;
                }
                Keys.onRightPressed: (event) => {
                    if (currentIndex % columns < columns - 1 && currentIndex < count - 1) {
                        Bigscreen.NavigationSoundEffects.playMovingSound();
                        moveCurrentIndexRight();
                    }
                    event.accepted = true;
                }
            }
        }

        // ===== Settings (gear) =====
        FocusScope {
            id: settingsPage
            readonly property var sections: [quickRow, systemRow]
            function focusFirst() { return root.moveFocus(sections, null, 1) && !root.tabBarHasFocus(); }

            Component {
                id: actionCard
                GtvCard {
                    id: settingCard
                    required property var modelData
                    required property int index
                    cardWidth: root.cardW
                    cardHeight: root.cardH
                    text: modelData.label
                    subtitle: modelData.action === "weather" ? weatherChip.city + "  ·  °" + weatherChip.unit : ""
                    iconSource: modelData.icon
                    onActivated: {
                        if (modelData.action === "weather") {
                            root.openWeatherPicker(settingCard);
                        } else if (modelData.action === "moviePlayer" || modelData.action === "seriesPlayer") {
                            root.chooseTitlePlayer(modelData.action === "moviePlayer", settingCard);
                        } else if (modelData.action === "youtubePlayer") {
                            root.chooseVideoPlayer(settingCard);
                        } else if (modelData.action === "search") {
                            root.openSearch(settingCard);
                        } else if (modelData.action === "update") {
                            systemUpdate.returnTo = settingCard;
                            systemUpdate.open();
                        } else if (modelData.action === "customizeHome") {
                            customizeHome.returnTo = settingCard;
                            customizeHome.open();
                        } else if (modelData.action === "steamSettings") {
                            root.openSteamSettings(settingCard);
                        } else if (modelData.action === "youtubeSettings") {
                            youtubeDialog.returnTo = settingCard;
                            youtubeDialog.open();
                        } else {
                            root.runAction(modelData.action);
                        }
                    }
                }
            }

            Flickable {
                id: settingsFlick
                anchors {
                    fill: parent
                    topMargin: root.contentTop
                }
                clip: true
                contentWidth: width
                contentHeight: settingsCol.implicitHeight + 120 * root.u
                boundsBehavior: Flickable.StopAtBounds

                ColumnLayout {
                    id: settingsCol
                    width: settingsFlick.width
                    spacing: 20 * root.u

                    GtvRow {
                        id: quickRow
                        title: i18n("Quick settings")
                        sideMargin: root.sideMargin
                        cardWidth: root.cardW
                        cardHeight: root.cardH
                        delegate: actionCard
                        model: [
                            { label: i18n("Movie player"), icon: "video-x-generic", action: "moviePlayer" },
                            { label: i18n("Series player"), icon: "video-x-generic", action: "seriesPlayer" },
                            { label: i18n("YouTube player"), icon: "video-x-generic", action: "youtubePlayer" },
                            { label: i18n("YouTube recommendations"), icon: "view-list-video", action: "youtubeSettings" },
                            { label: i18n("Steam"), icon: "input-gamepad", action: "steamSettings" },
                            { label: i18n("Customize Home"), icon: "configure", action: "customizeHome" },
                            { label: i18n("Weather"),       icon: "weather-few-clouds",             action: "weather" },
                            { label: i18n("Wi-Fi"),         icon: "network-wireless",               action: "kcm_mediacenter_wifi" },
                            { label: i18n("Bluetooth"),     icon: "preferences-system-bluetooth",   action: "kcm_mediacenter_bluetooth" },
                            { label: i18n("Display"),       icon: "preferences-desktop-display",    action: "kcm_mediacenter_display" },
                            { label: i18n("Audio"),         icon: "audio-volume-high",              action: "kcm_mediacenter_audiodevice" },
                            { label: i18n("Remote & input"), icon: "input-gamepad",                 action: "kcm_mediacenter_input" },
                            { label: i18n("Wallpaper"),     icon: "preferences-desktop-wallpaper",  action: "kcm_mediacenter_wallpaper" },
                            { label: i18n("Web apps"),      icon: "internet-web-browser",           action: "kcm_mediacenter_webapps" },
                            { label: i18n("KDE Connect"),   icon: "kdeconnect",                     action: "kcm_mediacenter_kdeconnect" }
                        ]
                        onNavigateUp: root.moveFocus(settingsPage.sections, quickRow, -1)
                        onNavigateDown: root.moveFocus(settingsPage.sections, quickRow, 1)
                        onGotFocus: root.ensureVisible(settingsFlick, quickRow, 0)
                    }
                    GtvRow {
                        id: systemRow
                        title: i18n("System")
                        sideMargin: root.sideMargin
                        cardWidth: root.cardW
                        cardHeight: root.cardH
                        delegate: actionCard
                        model: [
                            { label: i18n("System Update"), icon: "system-software-update", action: "update" },
                            { label: i18n("All settings"), icon: "preferences-system", action: "settings" },
                            { label: i18n("Search"),       icon: "search",             action: "search" },
                            { label: Bigscreen.Global.launchReason === "swap" ? i18n("Exit Bigscreen") : i18n("Power"),
                              icon: "system-shutdown", action: "power" }
                        ]
                        onNavigateUp: root.moveFocus(settingsPage.sections, systemRow, -1)
                        onNavigateDown: root.moveFocus(settingsPage.sections, systemRow, 1)
                        onGotFocus: root.ensureVisible(settingsFlick, systemRow, 0)
                    }
                }
            }
        }

        // ===== Watchlist (+) =====
        FocusScope {
            id: watchlistPage
            readonly property var sections: [watchlistRow]
            function focusFirst() { return root.moveFocus(sections, null, 1) && !root.tabBarHasFocus(); }

            QQC2.Label {
                anchors.centerIn: parent
                width: parent.width * 0.6
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                visible: watchlistRow.count === 0
                text: i18n("Your Watchlist is empty.\nPress Menu on a title in “Top picks for you” and choose “Add to Watchlist”.")
                color: "#9aa0a6"
                font.pixelSize: 26 * root.u
            }

            GtvRow {
                id: watchlistRow
                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    topMargin: root.contentTop
                }
                title: i18n("Watchlist")
                sideMargin: root.sideMargin
                cardWidth: root.posterW
                cardHeight: Math.round(root.posterW * 9 / 16)
                itemSpacing: root.posterSpacing
                viewHeight: root.posterRowHeight
                model: root.watchlist
                delegate: posterCard
                onNavigateUp: root.focusTabBar()
            }
        }

        GtvSteamLoader {
            id: gamesPage
            active: root.currentPage === 5
            host: root
            rows: root.steamDashboard.rows
            commands: root.steamShortcuts
            metadata: root.steamMetadata
            featuredGames: root.steamDashboard.featured
            feedStatus: root.steamFeedStatus
            retryDiscovery: Object.keys(root.steamPublicIssues).length > 0 && !root.steamPublicBusy
            onRetryRequested: root.refreshSteam(true)
        }

        GtvMusicPage {
            id: musicPage
            popupHost: root
            sideMargin: root.sideMargin
            contentTop: root.contentTop
            onNavigateUp: root.focusTabBar()
            onStartBridge: root.run('python3 -I "${XDG_DATA_HOME:-$HOME/.local/share}/fedoratv/scripts/fedoratv-music.py"',
                (code, output) => musicPage.bridgeStarted(code === 0 ? output.trim() : ""))
        }

        GtvStorePage {
            id: storePage
            popupHost: root
            sideMargin: root.sideMargin
            contentTop: root.contentTop
            cardWidth: root.cardW
            cardHeight: root.cardH
            desktopApps: root.installedApps
            onNavigateUp: root.focusTabBar()
            onRequested: (args, callback) => root.storeRequest(args, callback)
            onAppsChanged: job => root.refreshAfterStore(job)
            onOpenApp: app => root.openStoreApp(app)
            onAddApp: (app, games) => {
                if (games) {
                    root.editGame(app, true);
                } else {
                    root.addToYourApps(app);
                }
            }
        }

        GtvSearchPage {
            id: searchPage
            inset: root.contentTop
            keyboardParent: root
            sideMargin: root.sideMargin
            posterWidth: root.posterW
            posterHeight: Math.round(root.posterW * 9 / 16)
            apps: root.drawerApps
            games: root.gameLibrary
            gameSettings: root.gameSettings
            storeData: storePage.storeData
            history: root.readList(Plasmoid.configuration.searchHistory)
            request: (provider, term, callback) => root.helper("search", [provider, term], callback)
            cancel: source => root.cancelCommand(source)
            ensureVisible: (flick, item, inset) => root.ensureVisible(flick, item, inset)
            titleDelegate: posterCard
            videoDelegate: videoCard
            appDelegate: searchAppCard
            onRemember: term => {
                Plasmoid.configuration.searchHistory = JSON.stringify([term]
                    .concat(history.filter(old => old.toLowerCase() !== term.toLowerCase())).slice(0, 12));
            }
            onClearHistory: Plasmoid.configuration.searchHistory = "[]"
        }
    }

    // Darkens the area behind the nav bar once Home is scrolled past the hero top
    Rectangle {
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
        }
        height: root.contentTop + 24 * root.u
        opacity: root.currentPage === 0 ? Math.min(1, homeFlick.contentY / (80 * root.u)) : 0
        visible: opacity > 0
        gradient: Gradient {
            GradientStop { position: 0.0;  color: root.pageColor }
            GradientStop { position: 0.75; color: Qt.rgba(0.043, 0.051, 0.071, 0.92) }
            GradientStop { position: 1.0;  color: Qt.rgba(0.043, 0.051, 0.071, 0.0) }
        }
    }

    // ---- Top navigation bar ------------------------------------------------------
    FocusScope {
        id: topBar
        anchors {
            top: parent.top
            topMargin: root.barTop
            left: parent.left
            right: parent.right
            leftMargin: root.sideMargin
            rightMargin: root.sideMargin
        }
        height: root.barH
        z: 5

        // Own presses in the gaps too, before they can reach the hero below.
        MouseArea {
            anchors.fill: parent
            z: -1
        }

        Row {
            anchors.verticalCenter: parent.verticalCenter
            spacing: 16 * root.u

            // Profile badge
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                readonly property string userName: String(StandardPaths.writableLocation(StandardPaths.HomeLocation)).split("/").pop()
                width: 52 * root.u
                height: width
                radius: width / 2
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "#8ab4f8" }
                    GradientStop { position: 1.0; color: "#5b5fc7" }
                }
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.25)
                QQC2.Label {
                    anchors.centerIn: parent
                    text: (parent.userName.charAt(0) || "?").toUpperCase()
                    color: "white"
                    font.pixelSize: 24 * root.u
                    font.weight: Font.DemiBold
                }
            }

            GtvTab {
                id: tabSearch
                property Item previousFocus
                anchors.verticalCenter: parent.verticalCenter
                iconName: "search"
                KeyNavigation.right: tabHome
                Keys.onDownPressed: root.openSearch(tabSearch.previousFocus || root.tabForPage(root.currentPage))
                selected: root.currentPage === 8
                onActivated: root.openSearch(tabSearch.previousFocus || root.tabForPage(root.currentPage))
            }

            // Main navigation
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: mainTabs.implicitWidth + 12 * root.u
                height: root.barH
                radius: height / 2
                color: Qt.rgba(1, 1, 1, 0.12)

                Row {
                    id: mainTabs
                    anchors.centerIn: parent
                    spacing: 4 * root.u

                    GtvTab {
                        id: tabHome
                        text: i18n("Home")
                        selected: root.currentPage === 0
                        KeyNavigation.left: tabSearch
                        KeyNavigation.right: tabLive
                        Keys.onDownPressed: root.focusPage()
                        onActiveFocusChanged: if (activeFocus) root.currentPage = 0
                        onActivated: root.openPage(0)
                    }
                    GtvTab {
                        id: tabLive
                        visible: !root.hiddenHome("tabLive")
                        text: i18n("Live")
                        selected: root.currentPage === 1
                        KeyNavigation.left: tabHome
                        KeyNavigation.right: tabGames
                        Keys.onDownPressed: root.focusPage()
                        onActiveFocusChanged: if (activeFocus) root.currentPage = 1
                        onActivated: root.openPage(1)
                    }
                    GtvTab {
                        id: tabGames
                        visible: !root.hiddenHome("tabGames")
                        text: i18n("Steam")
                        selected: root.currentPage === 5
                        KeyNavigation.left: tabLive
                        KeyNavigation.right: tabMusic
                        Keys.onDownPressed: root.focusPage()
                        onActiveFocusChanged: if (activeFocus) root.currentPage = 5
                        onActivated: root.openPage(5)
                    }
                    GtvTab {
                        id: tabMusic
                        visible: !root.hiddenHome("tabMusic")
                        text: i18n("Music")
                        selected: root.currentPage === 6
                        KeyNavigation.left: tabGames
                        KeyNavigation.right: tabApps
                        Keys.onDownPressed: root.focusPage()
                        onActiveFocusChanged: if (activeFocus) root.currentPage = 6
                        onActivated: root.openPage(6)
                    }
                    GtvTab {
                        id: tabApps
                        text: i18n("Apps")
                        selected: root.currentPage === 2
                        KeyNavigation.left: tabMusic
                        KeyNavigation.right: tabStore
                        Keys.onDownPressed: root.focusPage()
                        onActiveFocusChanged: if (activeFocus) root.currentPage = 2
                        onActivated: root.openPage(2)
                    }
                    GtvTab {
                        id: tabStore
                        visible: !root.hiddenHome("tabStore")
                        text: i18n("Store")
                        selected: root.currentPage === 7
                        KeyNavigation.left: tabApps
                        KeyNavigation.right: tabWatchlist
                        Keys.onDownPressed: root.focusPage()
                        onActiveFocusChanged: if (activeFocus) root.currentPage = 7
                        onActivated: root.openPage(7)
                    }
                }
            }

            // Secondary pill: Watchlist (+), Home control, Settings
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: quickTabs.implicitWidth + 12 * root.u
                height: root.barH
                radius: height / 2
                color: Qt.rgba(1, 1, 1, 0.12)

                Row {
                    id: quickTabs
                    anchors.centerIn: parent
                    spacing: 4 * root.u

                    GtvTab {
                        id: tabWatchlist
                        iconName: "list-add"
                        selected: root.currentPage === 4
                        KeyNavigation.left: tabStore
                        KeyNavigation.right: tabHomeControl
                        Keys.onDownPressed: if (root.currentPage === 4) root.focusPage()
                        onActivated: root.openPage(4)
                    }
                    GtvTab {
                        id: tabHomeControl
                        iconName: "go-home"
                        KeyNavigation.left: tabWatchlist
                        KeyNavigation.right: tabSettings
                        Keys.onDownPressed: root.focusPage()
                        onActivated: root.runAction("kcm_mediacenter_kdeconnect")
                    }
                    GtvTab {
                        id: tabSettings
                        iconName: "settings-configure"
                        selected: root.currentPage === 3
                        KeyNavigation.left: tabHomeControl
                        KeyNavigation.right: weatherChip
                        Keys.onDownPressed: if (root.currentPage === 3) root.focusPage()
                        onActivated: root.openPage(3)
                    }
                }
            }
        }

        // Top right: weather chip, "Plasma TV", clock
        Row {
            anchors {
                right: parent.right
                verticalCenter: parent.verticalCenter
            }
            spacing: 18 * root.u

            GtvWeather {
                id: weatherChip
                anchors.verticalCenter: parent.verticalCenter
                KeyNavigation.left: tabSettings
                Keys.onDownPressed: root.focusPage()
                onActivated: root.openWeatherPicker(weatherChip)
            }

            QQC2.Label {
                anchors.verticalCenter: parent.verticalCenter
                text: "Plasma TV"
                color: Qt.rgba(1, 1, 1, 0.55)
                font.pixelSize: 19 * root.u
                font.weight: Font.Medium
                font.letterSpacing: 0.6 * root.u
            }
            QQC2.Label {
                id: clockLabel
                anchors.verticalCenter: parent.verticalCenter
                color: "white"
                font.pixelSize: 30 * root.u
                font.weight: Font.Medium
                function refresh() {
                    text = Qt.formatTime(new Date(), Qt.locale().timeFormat(Locale.ShortFormat));
                }
                Component.onCompleted: refresh()
                Timer {
                    interval: 10000
                    repeat: true
                    running: true
                    onTriggered: clockLabel.refresh()
                }
            }
        }
    }

    // ---- Weather city picker ---------------------------------------------------------
    GtvWeatherDialog {
        id: weatherDialog
        parent: root
        weather: weatherChip
    }

    GtvYouTubeDialog {
        id: youtubeDialog
        parent: root
        operation: (action, callback) => root.youtubeSettings(action, callback)
    }

    GtvUpdateDialog {
        id: systemUpdate
        parent: root
        request: (action, revision, callback) => {
            if (action === "status") {
                root.helper("update", ["status"], callback);
            } else {
                root.run('systemd-run --user --quiet --collect --unit=fedoratv-updater'
                    + ' --property=StandardOutput=null --property=StandardError=null'
                    + ' --setenv=XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"'
                    + ' --setenv=XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"'
                    + ' python3 "${XDG_DATA_HOME:-$HOME/.local/share}/fedoratv/scripts/fedoratv-update.py" '
                    + root.q(action) + " " + root.q(revision), callback);
            }
        }
    }

    GtvHomeDialog {
        id: customizeHome
        parent: root
        rows: root.configuredRows
        hiddenIds: root.homeSettings.hidden
        onToggle: id => root.toggleHome(id)
        onMove: (id, step) => root.moveHome(id, step)
        onReset: Plasmoid.configuration.homeLayout = "{}"
    }

    // ---- Actions popup ------------------------------------------------------------
    QQC2.Popup {
        id: actionsPopup
        property var item: null
        property var actions: []
        property Item returnTo: null

        parent: root
        anchors.centerIn: parent
        width: 620 * root.u
        modal: true
        focus: true
        padding: 28 * root.u
        closePolicy: QQC2.Popup.CloseOnEscape | QQC2.Popup.CloseOnPressOutside
        onOpened: {
            actionList.currentIndex = 0;
            actionList.forceActiveFocus();
        }
        onClosed: {
            const target = returnTo;
            returnTo = null;
            if (target && target.visible && target.enabled) {
                target.forceActiveFocus();
            } else if ((root.currentPage === 0 || root.currentPage === 5 || root.currentPage === 8) && root.focusPage()) {
                return;
            } else {
                root.focusTabBar();
            }
        }

        QQC2.Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.55) }
        background: Kirigami.ShadowedRectangle {
            radius: 24 * root.u
            color: "#1b1e25"
            border.width: 1
            border.color: Qt.rgba(1, 1, 1, 0.12)
            shadow.size: 40 * root.u
            shadow.color: Qt.rgba(0, 0, 0, 0.6)
        }

        contentItem: ColumnLayout {
            spacing: 18 * root.u

            QQC2.Label {
                Layout.fillWidth: true
                text: actionsPopup.item ? actionsPopup.item.title : ""
                color: "white"
                font.pixelSize: 32 * root.u
                elide: Text.ElideRight
            }
            RowLayout {
                id: gameInfo
                Layout.fillWidth: true
                readonly property var details: root.steamMetadata[actionsPopup.item?.gameId] || ({})
                visible: gameDescription.text.length > 0 || gamePortrait.status === Image.Ready
                spacing: 16 * root.u

                Image {
                    id: gamePortrait
                    Layout.preferredWidth: 84 * root.u
                    Layout.preferredHeight: 126 * root.u
                    source: gameInfo.details.portrait || ""
                    sourceSize.width: Math.ceil(84 * root.u * Screen.devicePixelRatio)
                    asynchronous: true
                    visible: status === Image.Ready
                }
                QQC2.Label {
                    id: gameDescription
                    Layout.fillWidth: true
                    readonly property var details: gameInfo.details
                    text: actionsPopup.item?.steamStatus ? [
                        !root.steamLocal.clients ? i18n("Detecting Steam…") : root.hasSteam
                            ? i18n("Detected Steam: %1", root.steamLocal.clients.join(", ")) : i18n("Steam is not installed"),
                        root.steamLocal.account ? i18n("Local Steam ID64: %1", root.steamLocal.account) : "",
                        actionsPopup.item.description || (root.steamLocal.configured
                            ? i18n("Steam Web API credentials saved") : i18n("Steam Web API credentials are optional"))
                    ].filter(Boolean).join("\n") : [details.genre, details.release, details.price,
                        details.discount ? "−" + details.discount + "%" : "", details.description, actionsPopup.item?.description].filter(Boolean).join("  ·  ")
                    visible: text.length > 0
                    textFormat: Text.PlainText
                    color: "#bdc1c6"
                    font.pixelSize: 19 * root.u
                    wrapMode: Text.WordWrap
                    maximumLineCount: 5
                    elide: Text.ElideRight
                }
            }
            ListView {
                id: actionList
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(contentHeight, root.height * 0.68)
                clip: contentHeight > height
                interactive: contentHeight > height
                spacing: 6 * root.u
                model: actionsPopup.actions
                keyNavigationEnabled: true

                function runCurrent() {
                    const a = actionsPopup.actions[currentIndex];
                    actionsPopup.close();
                    if (a) {
                        a.run();
                    }
                }
                Keys.onPressed: (event) => {
                    switch (event.key) {
                    case Qt.Key_Return:
                    case Qt.Key_Enter:
                    case Qt.Key_Select:
                    case Qt.Key_Space:
                        if (!event.isAutoRepeat) {
                            actionList.runCurrent();
                        }
                        event.accepted = true;
                        break;
                    case Qt.Key_Back:
                    case Qt.Key_Escape:
                    case Qt.Key_Menu:
                        actionsPopup.close();
                        event.accepted = true;
                        break;
                    case Qt.Key_Up:
                    case Qt.Key_Down:
                        Bigscreen.NavigationSoundEffects.playMovingSound();
                        event.accepted = false;
                        break;
                    default:
                        event.accepted = false;
                    }
                }

                delegate: Rectangle {
                    id: actionDelegate
                    required property var modelData
                    required property int index
                    readonly property bool current: ListView.isCurrentItem
                    width: ListView.view.width
                    height: 60 * root.u
                    radius: height / 2
                    color: current ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.06)

                    Row {
                        anchors {
                            left: parent.left
                            leftMargin: 22 * root.u
                            verticalCenter: parent.verticalCenter
                        }
                        spacing: 16 * root.u
                        Kirigami.Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 30 * root.u
                            height: width
                            source: actionDelegate.modelData.icon
                        }
                        QQC2.Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: actionDelegate.modelData.text
                            color: actionDelegate.current ? "#111111" : "white"
                            font.pixelSize: 23 * root.u
                            font.weight: actionDelegate.current ? Font.DemiBold : Font.Normal
                        }
                    }
                    TapHandler {
                        onTapped: {
                            actionList.currentIndex = actionDelegate.index;
                            actionList.runCurrent();
                        }
                    }
                }
            }
        }
    }
}
