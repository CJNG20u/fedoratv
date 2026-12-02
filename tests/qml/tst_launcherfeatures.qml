// SPDX-License-Identifier: MIT
import QtQuick
import QtTest
import "../../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui/gtv" as Gtv

Item {
    id: scene
    width: 900
    height: 650
    property var requests: []
    property var canceled: []
    property string launched: ""
    property string contextTitle: ""
    property var choices: []
    property var updateState: ({})
    property var finishUpdateRequest: null
    function i18n(message) { return message; }

    Gtv.GtvHero {
        id: hero
        width: scene.width
        height: 380
        items: [{ title: "Carousel", backdrop: "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGO4I8IAAALAAPGv/Ng2AAAAAElFTkSuQmCC" }]
        previewItems: picks.model
        previewIndex: picks.previewIndex
        onLaunchRequested: item => scene.launched = item.title
    }

    Gtv.GtvRow {
        id: picks
        y: 400
        width: scene.width
        height: implicitHeight
        previewEnabled: true
        model: [
            { title: "One", backdrop: "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGO4I8IAAALAAPGv/Ng2AAAAAElFTkSuQmCC" },
            { title: "Two", backdrop: "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNguCMCAAHQAPGURZOGAAAAAElFTkSuQmCC" },
            { title: "Three", backdrop: "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGMQYbgDAAEcAPHDkqMjAAAAAElFTkSuQmCC" }
        ]
        delegate: Gtv.GtvPosterCard {
            required property var modelData
            required property int index
            title: modelData.title
            menuOnHold: title === "Three"
            onMenuRequested: scene.contextTitle = title
            onActivated: scene.launched = title
            onHoveredChanged: {
                if (hovered) {
                    picks.hoverIndex = index;
                } else if (picks.hoverIndex === index) {
                    picks.hoverIndex = -1;
                }
            }
        }
    }

    Gtv.GtvSearchPage {
        id: search
        anchors.fill: parent
        visible: false
        keyboardParent: scene
        sideMargin: 30
        posterWidth: 180
        posterHeight: 100
        apps: [{ name: "Moonlight", icon: "input-gamepad" }, { name: "Calculator", icon: "accessories-calculator" }]
        appDelegate: Gtv.GtvCard {
            required property var modelData
            text: modelData.name
            iconSource: modelData.icon
            onActivated: scene.launched = modelData.name
        }
        request: (provider, term, done) => {
            const token = provider + ":" + term;
            scene.requests.push({ token: token, done: done });
            return token;
        }
        cancel: token => scene.canceled.push(token)
        ensureVisible: (flick, row, inset) => { flick.contentY = Math.max(0, row.y - inset); }
    }

    Gtv.GtvHomeDialog {
        id: customize
        parent: scene
        returnTo: picks
        rows: [{ id: "picks", title: "Top Picks" }, { id: "continue", title: "Continue Watching" }]
        onMove: (id, step) => scene.choices.push([id, step])
        onToggle: id => scene.choices.push(id)
    }

    Gtv.GtvUpdateDialog {
        id: update
        parent: scene
        returnTo: picks
        request: (action, revision, done) => {
            if (action === "status") {
                done(0, JSON.stringify(scene.updateState));
            } else {
                scene.choices.push([action, revision]);
                scene.finishUpdateRequest = done;
            }
        }
    }

    TestCase {
        name: "LauncherFeatures"
        when: windowShown

        function init() {
            picks.currentIndex = 0;
            picks.hoverIndex = -1;
            hero.forceActiveFocus();
            scene.launched = "";
            scene.contextTitle = "";
            scene.choices = [];
            scene.requests = [];
            scene.canceled = [];
            scene.updateState = { installed: "old", latest: "new", rollback: true,
                changes: Array(30).fill("Make System Update accessible with the remote.") };
            scene.finishUpdateRequest = null;
            update.state = scene.updateState;
            update.starting = false;
        }

        function test_focusRapidMovementAndActivation() {
            picks.forceActiveFocus();
            keyClick(Qt.Key_Right);
            compare(picks.currentIndex, 1);
            tryVerify(() => hero.current && hero.current.title === "Carousel");
            keyClick(Qt.Key_Right);
            compare(picks.currentIndex, 2);
            keyClick(Qt.Key_Return);
            compare(scene.launched, "Three");
            tryCompare(hero, "previewItem", picks.model[2]);
            verify(picks.activeFocus);
            hero.forceActiveFocus();
            tryCompare(hero, "previewItem", null);
            compare(hero.current.title, "Carousel");
        }

        function test_backdropUsesDisplayWidthAndClipsCrossfadeLayers() {
            const viewport = findChild(hero, "heroBackdropViewport");
            verify(viewport && viewport.clip);
            compare(viewport.height, hero.height);
            for (const width of [1920, 2560, 3840]) {
                hero.width = width;
                tryVerify(() => hero.backdropTextureWidth >= width);
                const layers = viewport.children.filter(child => child.sourceSize !== undefined);
                compare(layers.length, 2);
                for (const layer of layers) {
                    compare(layer.sourceSize.width, hero.backdropTextureWidth);
                }
            }
            hero.width = Qt.binding(() => scene.width);

            picks.currentIndex = 1;
            picks.forceActiveFocus();
            tryCompare(hero, "previewItem", picks.model[1]);
            tryCompare(hero, "outgoing", -1);
            const layers = viewport.children.filter(child => child.sourceSize !== undefined);
            compare(layers.filter(layer => layer.visible).length, 1);
            hero.forceActiveFocus();
            tryCompare(hero, "previewItem", null);
        }

        function test_previewUsesMatchingMetadataAndRecoversMissingBackdrop() {
            const original = hero.artSource;
            const card = picks.model[2].backdrop;
            const fallback = { id: "legacy", title: "Cached title", synopsis: "Cached synopsis",
                backdrop: "file:///nonexistent/fedoratv-backdrop.jpg", logo: card,
                card: card };
            const previousItems = picks.model;
            picks.model = [fallback];
            picks.forceActiveFocus();
            compare(hero.artSource, original);
            compare(hero.current.title, "Carousel");
            tryCompare(hero, "previewItem", fallback);
            compare(hero.artSource, card);
            compare(hero.current.id, "legacy");
            compare(hero.current.synopsis, "Cached synopsis");
            compare(hero.current.logo, fallback.logo);
            const logo = findChild(hero, "heroTitleLogo");
            verify(logo);
            tryCompare(logo, "status", Image.Ready);
            compare(String(logo.source), card);
            hero.forceActiveFocus();
            tryCompare(hero, "artSource", original);
            compare(hero.current.title, "Carousel");
            picks.model = previousItems;
        }

        function test_longOkOpensContextWithoutPlaying() {
            picks.currentIndex = 2;
            picks.forceActiveFocus();
            keyPress(Qt.Key_Return);
            tryCompare(scene, "contextTitle", "Three");
            keyRelease(Qt.Key_Return);
            compare(scene.launched, "");
        }

        function test_hoverAndStaleArtwork() {
            const list = picks.listView;
            verify(list);
            mouseMove(list, 100, 40);
            tryCompare(picks, "hoverIndex", 0);
            tryCompare(hero, "previewItem", picks.model[0]);
            tryVerify(() => hero.displayed >= 0);
            const displayed = hero.displayed;
            // A superseded layer finishing after the user moved must not become visible.
            hero.acceptArtwork(1 - displayed, { source: hero.artSource, status: Image.Ready });
            compare(hero.displayed, displayed);
            mouseMove(scene, 10, 10);
            tryCompare(hero, "previewItem", null);
        }

        function test_customizeRemoteAndReturnFocus() {
            customize.open();
            tryVerify(() => customize.opened);
            keyClick(Qt.Key_Right);
            compare(scene.choices[0], ["picks", 1]);
            keyClick(Qt.Key_Return);
            compare(scene.choices[1], "continue");
            keyClick(Qt.Key_Escape);
            tryVerify(() => !customize.opened);
            verify(picks.activeFocus);
        }

        function cleanup() {
            if (update.visible) {
                update.close();
                tryVerify(() => !update.visible);
            }
        }

        function updateFocus(text) {
            tryVerify(() => update.availableButtons.some(button => button.activeFocus && button.text === text),
                1000, "Expected update focus on " + text);
            const focused = update.availableButtons.find(button => button.activeFocus);
            verify(focused.background.border.width > 0);
            verify(!picks.activeFocus);
            return focused;
        }

        function verifyUpdateLabel(button, expected) {
            const label = button.contentItem;
            compare(label.text, expected);
            verify(label.visible, expected + " label is hidden");
            verify(waitForRendering(button), expected + " button did not render");
            const image = grabImage(scene);
            const scaleX = image.width / scene.width;
            const scaleY = image.height / scene.height;
            const start = button.mapToItem(scene, button.width / 4, button.height / 4);
            const end = button.mapToItem(scene, button.width * 3 / 4, button.height * 3 / 4);
            // Count bright pixels where the label sits, away from the white focus outline.
            let brightPixels = 0;
            for (let y = Math.ceil(start.y * scaleY); y < end.y * scaleY; ++y) {
                for (let x = Math.ceil(start.x * scaleX); x < end.x * scaleX; ++x) {
                    if (image.red(x, y) >= 190 && image.green(x, y) >= 190 && image.blue(x, y) >= 190)
                        ++brightPixels;
                }
            }
            verify(brightPixels >= 8, expected + " has no visible high-contrast label");
        }

        function test_updateLabelsRenderAcrossStates() {
            mouseMove(scene, 5, 5);
            update.open();
            tryVerify(() => update.opened);
            const buttons = update.availableButtons.slice();
            compare(buttons.map(button => button.text),
                ["Check for Updates", "Install Update", "View Changes", "Rollback", "Restart Plasma…", "Close"]);
            const check = updateFocus("Check for Updates");
            const install = buttons[1];
            tryCompare(install, "hovered", false);
            for (const button of buttons)
                verifyUpdateLabel(button, button.text);

            mouseMove(install, install.width / 2, install.height / 2);
            tryCompare(install, "hovered", true);
            verifyUpdateLabel(install, "Install Update");
            mousePress(install, install.width / 2, install.height / 2);
            tryCompare(install, "down", true);
            verifyUpdateLabel(install, "Install Update");
            mouseRelease(install, install.width / 2, install.height / 2);
            updateFocus("Cancel");
            keyClick(Qt.Key_Escape);
            compare(update.view, "actions");

            scene.updateState = Object.assign({}, scene.updateState, { busy: true });
            update.refresh(false);
            tryCompare(check, "enabled", false);
            for (const button of buttons.filter(button => !button.enabled))
                verifyUpdateLabel(button, button.text);
        }

        function test_updateNavigationAndChangelog() {
            update.open();
            tryVerify(() => update.opened);
            updateFocus("Check for Updates");
            keyClick(Qt.Key_Down);
            updateFocus("Install Update");
            keyClick(Qt.Key_Down);
            updateFocus("View Changes");
            keyClick(Qt.Key_Select);
            verifyUpdateLabel(updateFocus("Done"), "Done");
            const log = findChild(update.contentItem, "updateChangelog");
            verify(log && log.contentHeight > log.height);
            keyClick(Qt.Key_Down);
            verify(log.contentY > 0);
            keyClick(Qt.Key_Up);
            compare(log.contentY, 0);
            keyClick(Qt.Key_PageDown);
            verify(log.contentY > 0);
            keyClick(Qt.Key_Space);
            updateFocus("View Changes");
            keyClick(Qt.Key_Down);
            updateFocus("Rollback");
            keyClick(Qt.Key_Tab);
            updateFocus("Restart Plasma…");
            keyClick(Qt.Key_Tab, Qt.ShiftModifier);
            updateFocus("Rollback");
            keyClick(Qt.Key_Right);
            updateFocus("Rollback");
            keyClick(Qt.Key_Back);
            tryVerify(() => !update.opened);
            tryVerify(() => picks.activeFocus);
        }

        function test_updateConfirmation_data() {
            return [
                { tag: "install", steps: 1, action: "install", revision: "new", text: "Install Update" },
                { tag: "rollback", steps: 3, action: "rollback", revision: "", text: "Roll Back" },
                { tag: "restart", steps: 4, action: "restart", revision: "", text: "Restart Plasma" }
            ];
        }

        function test_updateConfirmation(data) {
            update.open();
            tryVerify(() => update.opened);
            for (let i = 0; i < data.steps; ++i)
                keyClick(Qt.Key_Down);
            const original = update.availableButtons.find(button => button.activeFocus);
            verify(waitForRendering(original));
            mouseClick(original);
            verifyUpdateLabel(updateFocus("Cancel"), "Cancel");
            verifyUpdateLabel(update.availableButtons[1], data.text);
            compare(update.pendingAction, data.action);
            compare(scene.choices.length, 0);
            keyClick(Qt.Key_Escape);
            updateFocus(original.text);
            keyClick(Qt.Key_Enter);
            updateFocus("Cancel");
            compare(scene.choices.length, 0);
            keyClick(Qt.Key_Down);
            updateFocus(data.text);
            keyClick(Qt.Key_Return);
            compare(scene.choices, [[data.action, data.revision]]);
            updateFocus("View Changes");

            scene.updateState = Object.assign({}, scene.updateState, { busy: true, message: "Working…" });
            scene.finishUpdateRequest(0, "");
            updateFocus("View Changes");
            keyClick(Qt.Key_Down);
            updateFocus("Close");
            keyClick(Qt.Key_Up);
            updateFocus("View Changes");

            scene.updateState = Object.assign({}, scene.updateState, { busy: false, installed: "new" });
            update.refresh(false);
            updateFocus("View Changes");
            keyClick(Qt.Key_Escape);
            tryVerify(() => !update.opened);
            tryVerify(() => picks.activeFocus);
        }

        function test_updateCheckKeepsFocusInsideWhileSearching() {
            scene.updateState = { installed: "old" };
            update.state = scene.updateState;
            update.open();
            tryVerify(() => update.opened);
            updateFocus("Check for Updates");
            keyClick(Qt.Key_Down);
            updateFocus("Restart Plasma…");
            keyClick(Qt.Key_Up);
            keyClick(Qt.Key_Space);
            compare(scene.choices, [["check", ""]]);
            updateFocus("Close");

            scene.updateState = { installed: "old", busy: true };
            scene.finishUpdateRequest(0, "");
            updateFocus("Close");
            scene.updateState = { installed: "old", latest: "new", busy: false };
            update.refresh(false);
            updateFocus("Check for Updates");
            keyClick(Qt.Key_Down);
            updateFocus("Install Update");
            keyClick(Qt.Key_Back);
            tryVerify(() => !update.opened);
            tryVerify(() => picks.activeFocus);
        }

        function test_applicationSearchUsesSharedCard() {
            search.visible = true;
            search.focusFirst();
            const query = search.sections()[0];
            query.text = "moon";
            const apps = search.sections().find(row => row.title === "Installed applications");
            verify(apps);
            compare(apps.count, 1);
            apps.forceActiveFocus();
            keyClick(Qt.Key_Return);
            compare(scene.launched, "Moonlight");
            query.text = "calc";
            tryVerify(() => apps.listView.currentItem?.text === "Calculator");
            apps.forceActiveFocus();
            keyClick(Qt.Key_Return);
            compare(scene.launched, "Calculator");
            query.clear();
            search.visible = false;
        }

        function queryAfterOffline() {
            const query = search.sections()[0];
            query.text = "calc";
            tryVerify(() => scene.requests.length === 12);
            scene.requests[11].done(1, "");
            verify(findChild(search, "searchRow-apps").visible);
            search.visible = false;
            compare(search.pending, 0);
            compare(scene.canceled.length, 7);
            scene.requests[8].done(0, '[{"id":"late"}]');
            compare(Object.keys(search.results).length, 0);
            query.clear();
        }

        function test_searchDebouncesAndCancelsStaleResults() {
            search.visible = true;
            search.focusFirst();
            keyClick(Qt.Key_A);
            keyClick(Qt.Key_B);
            tryVerify(() => scene.requests.length === 4);
            compare(scene.requests[0].token, "movie:ab");
            keyClick(Qt.Key_C);
            compare(scene.canceled.length, 4);
            scene.requests[0].done(0, '[{"id":"stale"}]');
            compare(Object.keys(search.results).length, 0);
            tryVerify(() => scene.requests.length === 8);
            scene.requests[4].done(0, '[{"id":"fresh"},{"id":"fresh"},null]');
            scene.requests[5].done(0, '{"unexpected":true}');
            scene.requests[6].done(0, "[]");
            scene.requests[7].done(1, "");
            compare(search.pending, 0);
            compare(search.errors, 2);
            compare(search.results.movie.length, 1);
            verify(!findChild(search, "searchRow-youtube").visible);
            verify(!findChild(search, "searchRow-steam").visible);
            compare(search.results.movie[0].id, "fresh");
            queryAfterOffline();
            search.visible = false;
        }
    }
}
