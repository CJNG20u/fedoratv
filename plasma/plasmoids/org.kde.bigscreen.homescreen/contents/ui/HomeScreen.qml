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
            StateChangeScript { script: root.restoreFocus() }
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
                root.lastFocus = item;
            }
        }
    }

    // ---- Back key: content -> nav bar -> Home tab -> home overlay ----------
    Bigscreen.BackHandler.enabled: !titleLaunchOverlay.visible && !tabHome.activeFocus
        && !actionsPopup.opened && !weatherDialog.opened && !youtubeDialog.opened && !gameSearch.keyboardOpen
        && !musicPage.dialogOpen && !storePage.dialogOpen
    Bigscreen.BackHandler.onActivated: {
        Bigscreen.NavigationRumble.playNavigationRumble();
        if (root.tabBarHasFocus()) {
            root.currentPage = 0;
            tabHome.forceActiveFocus();
        } else {
            root.focusTabBar();
        }
    }

    // ---- Helpers ---------------------------------------------------------
    function restoreFocus() {
        if (pendingTitleLaunch) {
            titleLaunchOverlay.forceActiveFocus();
        } else if (lastFocus && lastFocus.visible) {
            lastFocus.forceActiveFocus();
        } else if (!focusPage()) {
            tabForPage(currentPage).forceActiveFocus();
        }
    }

    function tabForPage(page) {
        return [tabHome, tabLive, tabApps, tabSettings, tabWatchlist, tabGames, tabMusic, tabStore][page];
    }

    function tabBarHasFocus() {
        return topBar.activeFocus;
    }

    function focusTabBar() {
        Bigscreen.NavigationSoundEffects.playMovingSound();
        tabForPage(currentPage).forceActiveFocus();
    }

    function focusPage() {
        const page = [homePage, livePage, appsPage, settingsPage, watchlistPage, gamesPage, musicPage, storePage][currentPage];
        if (page.focusFirst()) {
            Bigscreen.NavigationSoundEffects.playMovingSound();
            return true;
        }
        return false;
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
    Timer {     // at startup, then every 10 minutes
        interval: 10 * 60 * 1000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: root.scanApps()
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
            const value = JSON.parse(Plasmoid.configuration.games);
            return {
                pinned: Array.isArray(value.pinned) ? value.pinned : [],
                hidden: Array.isArray(value.hidden) ? value.hidden : [],
                order: Array.isArray(value.order) ? value.order : []
            };
        } catch (err) {
            return { pinned: [], hidden: [], order: [] };
        }
    }
    readonly property var gameLibrary: Games.library(installedApps, gameSettings)
    function editGame(app, add) {
        Plasmoid.configuration.games = JSON.stringify(Games.edit(gameSettings, app.id, add));
    }
    function moveGame(app, step) {
        Plasmoid.configuration.games = JSON.stringify(Games.move(gameSettings, gameLibrary, app.id, step));
        restoreGameTile(app.id);
    }
    function restoreGameTile(id) {
        Qt.callLater(function() {
            if (root.currentPage !== 5) {
                return;
            }
            var index = Games.search(root.gameLibrary, gameSearch.text).findIndex(app => app.id === id);
            if (index >= 0) {
                gamesRow.currentIndex = index;
            }
            gamesPage.focusFirst();
        });
    }
    function openGameActions(app, returnTo) {
        const actions = [{ text: i18n("Open %1", app.name), icon: app.icon, run: () => root.openApp(app) }];
        if (Games.isSteam(app)) {
            actions.push({ text: i18n("Open Steam Big Picture"), icon: "input-gamepad", run: () => {
                Plasmoid.showAppLaunchScreen(app.name, app.icon);
                root.run(app.id.toLowerCase() === "com.valvesoftware.steam"
                    ? "flatpak run com.valvesoftware.Steam -bigpicture" : "steam -bigpicture");
            } });
        }
        const index = gameLibrary.findIndex(item => item.id === app.id);
        if (index > 0) {
            actions.push({ text: i18n("Move left"), icon: "go-previous", run: () => root.moveGame(app, -1) });
        }
        if (index < gameLibrary.length - 1) {
            actions.push({ text: i18n("Move right"), icon: "go-next", run: () => root.moveGame(app, 1) });
        }
        actions.push({ text: i18n("Remove from Games"), icon: "list-remove", run: () => {
            root.editGame(app, false);
            root.restoreGameTile("");
        } });
        actionsPopup.item = { title: app.name };
        actionsPopup.actions = actions;
        actionsPopup.returnTo = returnTo;
        actionsPopup.open();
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
    readonly property var xlabytVideoApp: ({ key: "xlabyt", name: "xLab YT", icon: "video-x-generic" })
    property string xlabytServer: ""
    property string youtubeSource: "automatic"

    function chooseYouTubeSource(returnTo) {
        showSettingChoices(i18n("YouTube feed"), [
            { key: "automatic", name: i18n("Automatic"), icon: "view-refresh" },
            { key: "public", name: i18n("Public Trending"), icon: "applications-internet" },
            { key: "xlabyt", name: i18n("xLab YT Recommendations"), icon: "network-server" }
        ], youtubeSource, value => {
            root.runXlabyt("save-source", value, code => {
                if (code === 0) {
                    root.youtubeSource = value;
                    root.refreshFeed();
                }
            });
        }, returnTo);
    }
    readonly property var videoApps: {
        const apps = Catalog.videoDesktopAdapters.map(key => appByKey(key)).filter(app =>
            app && ((app.path && app.takesUri) || (app.key === "vacuumtube"
                && app.id === "rocks.shy.VacuumTube")));
        if (xlabytServer) {
            apps.push(xlabytVideoApp);
        }
        return apps.concat([browserVideoApp]);
    }
    readonly property var videoApp: Catalog.preferredPlayer(videoApps, Plasmoid.configuration.youtubePlayer)

    function runXlabyt(action, value, callback) {
        run('python3 -I "${XDG_DATA_HOME:-$HOME/.local/share}/fedoratv/scripts/fedoratv-feed.py" --xlabyt '
            + q(action) + " " + q(value), callback);
    }

    function chooseVideoPlayer(returnTo) {
        const freeTube = appByKey("freetube");
        const otherApps = videoApps.filter(app => !["freetube", "xlabyt", "browser"].includes(app.key));
        chooseSetting(i18n("YouTube player"), [
            { key: "automatic", name: i18n("Automatic"), icon: "view-refresh" },
            { key: "freetube", name: "FreeTube", icon: freeTube ? freeTube.icon : "video-x-generic" },
            xlabytVideoApp, browserVideoApp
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
            if (!removed || scannedApps.some(app => app.id === removed)) {
                return;
            }
            var stale = removedStoreIds.includes(removed);
            if (!stale) {
                removedStoreIds = removedStoreIds.concat([removed]);
            }
            Plasmoid.configuration.pinnedApps = JSON.stringify(pinnedIds.filter(id => id !== removed));
            Plasmoid.configuration.games = JSON.stringify({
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
        runXlabyt("read-source", "", (code, out) => {
            if (code === 0) {
                root.youtubeSource = out.trim();
            }
        });
        runXlabyt("read", "", (code, out) => {
            if (code === 0 && !youtubeDialog.opened) {
                root.xlabytServer = out.trim();
            }
        });
    }
    Timer {     // pick up the refresh started above
        id: feedRetry
        interval: 45000
        onTriggered: root.loadFeed()
    }

    function fileUrl(path) {
        return path ? "file://" + encodeURI(path) : "";
    }
    function toTitle(i) {
        return {
            kind: "title",
            id: i.id,
            type: i.type,
            imdbId: i.imdbId || "",
            tmdbId: i.tmdbId || "",
            title: i.title,
            tag: [i.provider, i.category, i.year].filter(Boolean).join("  ·  "),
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
        if (pendingTitleLaunch) {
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
            if (app.key === "xlabyt") {
                runXlabyt("open", item.id, fallback);
            } else if (app.key === "vacuumtube" && app.id === "rocks.shy.VacuumTube") {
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
        acts.push({ text: added ? i18n("Remove from Games") : i18n("Add to Games"),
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
            onPointerSelected: yourAppsRow.currentIndex = index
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
            badgeIcon: root.titlePlayer(modelData)?.icon ?? ""
            onActivated: root.playTitle(modelData, poster)
            onMenuRequested: root.openActions(modelData, poster)
        }
    }
    Component {
        id: videoCard   // YouTube
        GtvPosterCard {
            id: video
            required property var modelData
            required property int index
            cardWidth: root.posterW
            title: modelData.title + (modelData.channel ? "  ·  " + modelData.channel : "")
            artSource: modelData.card
            badgeIcon: root.videoApp ? root.videoApp.icon : ""
            onActivated: root.playVideo(modelData, video)
            onMenuRequested: root.openActions(modelData, video)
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
            // hero, Top picks, Your apps, then the feed rows (YouTube, addon catalogs)
            readonly property var sections: {
                const s = [hero, picksRow, yourAppsRow];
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
                        items: root.heroItems
                        onLaunchRequested: (item) => root.activate(item, hero)
                        onMenuRequested: (item) => root.openActions(item, hero)
                        onNavigateUp: root.moveFocus(homePage.sections, hero, -1)
                        onNavigateDown: root.moveFocus(homePage.sections, hero, 1)
                        onGotFocus: root.ensureVisible(homeFlick, hero, 0)
                    }
                    GtvRow {
                        id: picksRow
                        // Sits over the hero's faded bottom edge
                        Layout.topMargin: hero.visible ? -root.heroOverlap : root.contentTop
                        title: i18n("Top picks for you")
                        sideMargin: root.sideMargin
                        cardWidth: root.posterW
                        cardHeight: Math.round(root.posterW * 9 / 16)
                        itemSpacing: root.posterSpacing
                        viewHeight: root.posterRowHeight
                        model: root.topPicks
                        delegate: posterCard
                        onNavigateUp: root.moveFocus(homePage.sections, picksRow, -1)
                        onNavigateDown: root.moveFocus(homePage.sections, picksRow, 1)
                        onGotFocus: root.ensureVisible(homeFlick, picksRow, root.contentTop)
                    }
                    GtvRow {
                        id: yourAppsRow
                        title: i18n("Your apps")
                        visible: Plasmoid.configuration.showApplications && count > 0
                        sideMargin: root.sideMargin
                        cardWidth: root.circleD * 1.12 + 8 * root.u
                        cardHeight: root.circleD
                        itemSpacing: 34 * root.u
                        viewHeight: root.circleD * 1.06 + 8 * root.u + root.circleD + 44 * root.u + 6 * root.u
                        model: root.yourApps
                        delegate: circleCard
                        onNavigateUp: root.moveFocus(homePage.sections, yourAppsRow, -1)
                        onNavigateDown: root.moveFocus(homePage.sections, yourAppsRow, 1)
                        onGotFocus: root.ensureVisible(homeFlick, yourAppsRow, root.contentTop)
                    }
                    // "Trending on YouTube" + personal catalogs from installed Stremio/Nuvio addons
                    Repeater {
                        id: feedRepeater
                        model: root.feedRows.filter(row => row.source !== "xlabyt"
                            || (root.youtubeSource !== "public" && root.xlabytServer))
                        delegate: GtvRow {
                            id: feedRow
                            required property var modelData
                            title: modelData.title
                            sideMargin: root.sideMargin
                            cardWidth: root.posterW
                            cardHeight: Math.round(root.posterW * 9 / 16)
                            itemSpacing: root.posterSpacing
                            viewHeight: root.posterRowHeight
                            model: modelData.items
                            delegate: modelData.kind === "video" ? videoCard : posterCard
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
                anchors {
                    fill: parent
                    topMargin: root.contentTop
                    leftMargin: root.sideMargin
                    rightMargin: root.sideMargin - 36 * root.u
                }
                clip: true
                readonly property int columns: Math.max(3, Math.floor(width / (root.cardW + 36 * root.u)))
                readonly property real tileW: cellWidth - 36 * root.u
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
                    menuOnHold: true
                    text: modelData.name
                    subtitle: modelData.comment
                    iconSource: modelData.icon
                    onPointerSelected: appsGrid.currentIndex = index
                    onActivated: root.openApp(modelData)
                    onMenuRequested: root.openAppActions(modelData, gridTile)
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
                        } else if (modelData.action === "youtubeSource") {
                            root.chooseYouTubeSource(settingCard);
                        } else if (modelData.action === "xlabyt") {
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
                            { label: i18n("YouTube feed"), icon: "view-list-video", action: "youtubeSource" },
                            { label: i18n("xLab YT server"), icon: "network-server", action: "xlabyt" },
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

        FocusScope {
            id: gamesPage
            function focusFirst() {
                if (gamesRow.visible) {
                    gamesRow.forceActiveFocus();
                } else {
                    gameSearch.forceActiveFocus();
                }
                return true;
            }

            GtvSearchField {
                id: gameSearch
                x: root.sideMargin
                y: root.contentTop
                width: Math.min(parent.width / 2, 500 * root.u)
                placeholderText: i18n("Search games")
                onNavigateUp: root.focusTabBar()
                onNavigateDown: if (gamesRow.visible) gamesRow.forceActiveFocus()
            }

            QQC2.Label {
                anchors.centerIn: parent
                visible: !gamesRow.visible
                text: gameSearch.text ? i18n("No matching games")
                    : i18n("Installed games appear here. Use the Apps menu to add more.")
                color: "#bdc1c6"
            }

            GtvRow {
                id: gamesRow
                anchors { left: parent.left; right: parent.right; top: gameSearch.bottom; topMargin: 32 * root.u }
                title: i18n("Game library")
                sideMargin: root.sideMargin
                cardWidth: root.cardW
                cardHeight: root.cardH
                model: Games.search(root.gameLibrary, gameSearch.text)
                onNavigateUp: gameSearch.forceActiveFocus()
                delegate: GtvCard {
                    id: gameTile
                    required property var modelData
                    required property int index
                    cardWidth: root.cardW
                    cardHeight: root.cardH
                    glass: true
                    menuOnHold: true
                    text: modelData.name
                    iconSource: modelData.icon || "input-gamepad"
                    artworkSource: root.fileUrl(modelData.artwork)
                    onPointerSelected: gamesRow.currentIndex = index
                    onActivated: root.openApp(modelData)
                    onMenuRequested: root.openGameActions(modelData, gameTile)
                }
            }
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
                anchors.verticalCenter: parent.verticalCenter
                iconName: "search"
                KeyNavigation.right: tabHome
                Keys.onDownPressed: root.focusPage()
                onActivated: root.runAction("search")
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
                        text: i18n("Games")
                        selected: root.currentPage === 5
                        KeyNavigation.left: tabLive
                        KeyNavigation.right: tabMusic
                        Keys.onDownPressed: root.focusPage()
                        onActiveFocusChanged: if (activeFocus) root.currentPage = 5
                        onActivated: root.openPage(5)
                    }
                    GtvTab {
                        id: tabMusic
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
        server: root.xlabytServer
        operation: (action, value, callback) => root.runXlabyt(action, value, callback)
        onServerSaved: value => {
            root.xlabytServer = value;
            root.refreshFeed();
        }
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
            } else if (root.currentPage === 0 && yourAppsRow.visible) {
                yourAppsRow.forceActiveFocus();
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
            ListView {
                id: actionList
                Layout.fillWidth: true
                Layout.preferredHeight: contentHeight
                interactive: false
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
