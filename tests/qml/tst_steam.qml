// SPDX-License-Identifier: MIT
import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import QtTest
import "../../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui/gtv" as Gtv
import "../../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui/gtv/games.js" as Games

Item {
    id: scene
    width: 960
    height: 720
    readonly property real u: 1
    readonly property real posterW: 200
    readonly property real posterSpacing: 20
    readonly property real heroOverlap: 95
    readonly property real contentTop: 82
    readonly property real sideMargin: 35
    readonly property real heroH: 440
    readonly property var steamRowTitles: ({ other: "Other Games", popular: "Popular on Steam",
        top_sellers: "Top Sellers", specials: "Special Offers", new_releases: "New Releases" })
    property var publicRows: ({})
    property string feedStatus: "Loading Steam discovery…"
    property bool retryDiscovery: false
    property string shortcut: ""
    readonly property var dashboard: Games.dashboard([], [], {}, publicRows, Games.normalize({}))
    property string launched: ""
    property string details: ""
    property Item returnFocus
    property int currentPage: 0
    property var gameRows: []
    property var cachedArtwork: ({})
    property int artworkRequests: 0
    readonly property string red: "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGO4I8IAAALAAPGv/Ng2AAAAAElFTkSuQmCC"
    readonly property string green: "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNguCMCAAHQAPGURZOGAAAAAElFTkSuQmCC"

    function i18n(message) { return message; }
    function fileUrl(path) { return path || ""; }
    function gameActionLabel(app) { return "Open"; }
    function loadSteamArtwork(app) { artworkRequests++; }
    function activateGame(app, target) { launched = app.id; }
    function openGameActions(app, target) {
        details = app.id;
        returnFocus = target;
        popup.open();
    }
    function moveFocus(sections, from, step) {
        const next = sections[sections.indexOf(from) + step];
        if (next) {
            next.forceActiveFocus();
        }
        return !!next;
    }
    function ensureVisible(flick, item, inset) { flick.contentY = item.y; }

    StackLayout {
        anchors.fill: parent
        currentIndex: scene.currentPage

        Item { id: homePage }
        Gtv.GtvSteamLoader {
            id: page
            active: scene.currentPage === 1
            host: scene
            commands: [
                { id: "install", name: "Install Steam", icon: "input-gamepad", run: () => { scene.shortcut = "install"; } },
                { id: "settings", name: "Steam Settings", icon: "configure", run: () => { scene.shortcut = "settings"; } }
            ]
            rows: scene.gameRows.concat(scene.dashboard.rows)
            featuredGames: scene.dashboard.featured
            metadata: scene.cachedArtwork
            feedStatus: scene.feedStatus
            retryDiscovery: scene.retryDiscovery
            onRetryRequested: scene.shortcut = "retry"
        }
    }

    Controls.Popup {
        id: popup
        modal: true
        focus: true
        width: 240
        height: 120
        onClosed: scene.returnFocus?.forceActiveFocus()
    }

    TestCase {
        name: "SteamDashboard"
        when: windowShown

        function cleanup() {
            popup.close();
            scene.currentPage = 0;
            scene.gameRows = [];
            scene.cachedArtwork = {};
            scene.artworkRequests = 0;
            scene.launched = "";
            scene.details = "";
            scene.publicRows = {};
            scene.feedStatus = "Loading Steam discovery…";
            scene.retryDiscovery = false;
            scene.shortcut = "";
        }

        function test_coldStartupAndMissingSteam() {
            compare(page.status, Loader.Null);
            compare(page.steamPage, null);
            verify(!page.keyboardOpen);
            verify(!page.focusFirst());
            page.focusGame("not-loaded");

            // Scan results can change behind Home without creating Steam visuals.
            scene.gameRows = [{ key: "other", items: [{ id: "moonlight", name: "Moonlight" }] }];
            wait(400);
            compare(page.steamPage, null);
            compare(scene.artworkRequests, 0);
            scene.gameRows = [];
            scene.currentPage = 1;

            tryCompare(page, "status", Loader.Ready);
            const hero = findChild(page, "steamHero");
            verify(page.focusFirst());
            compare(hero.current.title, "Steam");
            const install = findChild(page, "steamShortcut-install");
            const settings = findChild(page, "steamShortcut-settings");
            verify(install.visible && install.width > 0 && install.activeFocus);
            verify(settings.visible && settings.width > 0);
            keyClick(Qt.Key_Return);
            compare(scene.shortcut, "install");
            keyClick(Qt.Key_Right);
            verify(settings.activeFocus);
            keyClick(Qt.Key_Return);
            compare(scene.shortcut, "settings");
            compare(findChild(hero, "colorExtractor").item, null);
        }

        function checkDiscovery(rows, metadata) {
            scene.currentPage = 1;
            tryCompare(page, "status", Loader.Ready);
            scene.gameRows = [{ key: "other", items: [{ id: "mahjong", name: "Mahjong", icon: "applications-games" }] }];
            scene.cachedArtwork = metadata;
            scene.publicRows = rows;
            const hero = findChild(page, "steamHero");
            const featured = rows.popular[0];
            const info = metadata["steam_app_" + featured.appid];
            tryCompare(hero, "artSource", info.backdrop);
            compare(hero.current.title, featured.name);
            compare(hero.current.synopsis, info.description);
            tryCompare(findChild(hero, "heroTitleLogo"), "status", Image.Ready);
            verify(page.focusFirst());
            keyClick(Qt.Key_Down);
            verify(findChild(page, "steamShortcut-install").activeFocus);
            for (const key of ["popular", "top_sellers", "specials", "new_releases"]) {
                const row = findChild(page, "steamRow-" + key);
                verify(row && row.visible && row.count > 0);
            }
        }

        function test_discoveryArrivesAfterLocalRows() {
            const example = { appid: "620", name: "Portal 2", card: scene.red };
            scene.feedStatus = "";
            checkDiscovery({ popular: [example], top_sellers: [example], specials: [example], new_releases: [example] },
                { steam_app_620: { backdrop: scene.green, logo: scene.red, description: "Example description" } });
        }

        function test_offlineDiscoveryRetry() {
            scene.feedStatus = "Steam is offline. Check your connection and retry.";
            scene.retryDiscovery = true;
            scene.currentPage = 1;
            verify(page.focusFirst());
            compare(findChild(page, "steamFeedStatus").text, scene.feedStatus);
            keyClick(Qt.Key_Right);
            keyClick(Qt.Key_Right);
            verify(findChild(page, "steamShortcut-retry-discovery").activeFocus);
            keyClick(Qt.Key_Return);
            compare(scene.shortcut, "retry");
            verify(findChild(page, "steamShortcut-install").activeFocus);
        }

        function test_repeatedArtworkAndTabChanges() {
            scene.gameRows = [{ key: "other", items: [
                { id: "moonlight", name: "Moonlight", backdrop: scene.red },
                { id: "minecraft", name: "Minecraft", backdrop: scene.green }
            ] }];
            for (let visit = 0; visit < 4; ++visit) {
                scene.currentPage = 1;
                tryCompare(page, "status", Loader.Ready);
                const hero = findChild(page, "steamHero");
                const row = findChild(page, "steamRow-other");
                verify(page.focusFirst());
                row.forceActiveFocus();
                keyClick(Qt.Key_Right);
                keyClick(Qt.Key_Left);
                keyClick(Qt.Key_Right);
                tryCompare(hero, "artSource", scene.green);
                compare(hero.current.title, "Minecraft");
                compare(findChild(hero, "colorExtractor").item, null);
                const card = row.listView.currentItem;
                verify(card);
                compare(findChild(card, "colorExtractor").item, null);

                // Rebind assets as the library refreshes and leave while the preview is pending.
                scene.cachedArtwork = { minecraft: { description: "Refreshed" } };
                keyClick(Qt.Key_Left);
                scene.currentPage = 0;
                tryCompare(page, "status", Loader.Null);
                verify(!page.focusFirst());
                homePage.forceActiveFocus();
                compare(page.steamPage, null);
            }
        }

        function test_remoteLaunchDetailsAndDynamicPreview() {
            scene.gameRows = [{ key: "other", items: [{ id: "moonlight", name: "Moonlight" },
                { id: "minecraft", name: "Minecraft" }] }];
            scene.currentPage = 1;
            tryCompare(page, "status", Loader.Ready);
            const hero = findChild(page, "steamHero");
            const row = findChild(page, "steamRow-other");
            verify(hero);
            verify(row);
            verify(page.focusFirst());
            compare(hero.current.title, "Steam");
            keyClick(Qt.Key_Down);
            keyClick(Qt.Key_Down);
            verify(row.activeFocus);
            keyClick(Qt.Key_Right);
            tryVerify(() => hero.current?.title === "Minecraft");
            keyClick(Qt.Key_Menu);
            tryVerify(() => popup.opened);
            compare(scene.details, "minecraft");
            compare(scene.launched, "");
            keyClick(Qt.Key_Escape);
            tryVerify(() => row.activeFocus);
            keyClick(Qt.Key_Return);
            compare(scene.launched, "minecraft");
            keyClick(Qt.Key_Left);
            tryVerify(() => hero.current?.title === "Moonlight");
            keyPress(Qt.Key_Return);
            tryVerify(() => popup.opened);
            keyRelease(Qt.Key_Return);
            compare(scene.details, "moonlight");
            compare(scene.launched, "minecraft");
        }
    }
}
