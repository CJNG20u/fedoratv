// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT

import QtQuick
import QtQuick.Window
import QtQuick.Controls as QQC2
import QtTest
import "../../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui/gtv" as Gtv

Item {
    id: scene
    width: 1000
    height: 700

    readonly property string appId: "rocks.shy.VacuumTube"
    readonly property string ref: "app/" + appId + "/x86_64/stable"
    property var remotes
    property var installed
    property var transaction
    property var requests
    property var openedApp
    property int refreshes
    property int detailsRequests

    // Plasma injects this into the homescreen context.
    function i18n(message, value) {
        return value === undefined ? message : message.arg(value);
    }

    Gtv.GtvStorePage {
        id: store
        anchors.fill: parent
        popupHost: scene
        sideMargin: 40
        contentTop: 25
        cardWidth: 180
        cardHeight: 100
        desktopApps: []
        onRequested: (args, reply) => {
            switch (args[0]) {
            case "snapshot":
                reply({ available: true, flathub: scene.remotes, installed: scene.installed,
                    catalog: [{ id: scene.appId, name: "VacuumTube", kind: "flatpak", featured: true }] });
                break;
            case "details":
                scene.detailsRequests++;
                reply({});
                break;
            case "start":
                scene.requests = scene.requests.concat([args.slice(1)]);
                scene.transaction = { id: "job", operation: args[1], appId: args[2],
                    scope: args[3], status: "running", progress: 42, message: "Working" };
                reply(scene.transaction);
                break;
            case "poll":
                reply(scene.transaction);
                break;
            case "cancel":
                scene.requests = scene.requests.concat([args]);
                reply({});
                break;
            }
        }
        onOpenApp: app => scene.openedApp = app
        onAppsChanged: scene.refreshes++
    }

    Gtv.GtvSearchPage {
        id: search
        visible: false
        anchors.fill: parent
        keyboardParent: scene
        sideMargin: 40
        posterWidth: 180
        posterHeight: 100
        storeData: store.storeData
        request: () => ""
        cancel: () => {}
        ensureVisible: () => {}
        appDelegate: Gtv.GtvCard {
            id: tile
            required property var modelData
            required property int index
            cardWidth: search.posterWidth
            cardHeight: search.posterHeight
            text: modelData.name
            onActivated: store.showDetails(modelData, tile, -1, search.restoreStoreFocus)
        }
    }

    TestCase {
        name: "Store"
        when: windowShown

        function init() {
            scene.remotes = ["user"];
            scene.installed = [];
            scene.requests = [];
            scene.openedApp = null;
            scene.refreshes = 0;
            scene.detailsRequests = 0;
            failOnWarning(/QML Popup|ReferenceError|TypeError/);
            search.visible = false;
            store.visible = true;
            store.job = {};
            store.refresh();
            store.focusFirst();
        }

        function focusCard() {
            keyClick(Qt.Key_Down);
            tryVerify(() => scene.Window.window.activeFocusItem?.text === "VacuumTube");
            keyClick(Qt.Key_Up);
            focusedAction("Refresh");
            keyClick(Qt.Key_Down);
            focusedAction("VacuumTube");
            return scene.Window.window.activeFocusItem;
        }

        function focusedAction(text) {
            tryVerify(() => scene.Window.window.activeFocusItem?.text === text);
        }

        function verifyPopup(name, action) {
            const popup = findChild(store, name);
            verify(popup);
            compare(popup.parent, scene);
            tryCompare(popup, "visible", true);
            tryCompare(popup, "opened", true);
            compare(popup.contentItem.Window.window, scene.Window.window);
            verify(QQC2.Overlay.overlay);
            let item = popup.contentItem;
            while (item && item !== QQC2.Overlay.overlay) {
                item = item.parent;
            }
            compare(item, QQC2.Overlay.overlay);
            focusedAction(action);
            return popup;
        }

        function finish(status, message) {
            scene.transaction = Object.assign({}, scene.transaction, { status, message });
            tryCompare(store, "busy", false, 2000);
            compare(store.job.message, message);
        }

        function test_universalSearchInstallAndRestoreFocus() {
            store.visible = false;
            search.visible = true;
            search.focusFirst();
            const query = findChild(search, "universalSearchField");
            query.text = "vacuum";
            keyClick(Qt.Key_Down);
            keyClick(Qt.Key_Down);
            focusedAction("VacuumTube");
            keyClick(Qt.Key_Select);
            verifyPopup("storeDetailsPopup", "Install");
            keyClick(Qt.Key_Select);
            compare(scene.requests[0], ["install", scene.appId, "", ""]);
            scene.installed = [{ id: scene.appId, ref: scene.ref, scope: "user", origin: "flathub" }];
            finish("completed", "Installed");
            focusedAction("Open");
            keyClick(Qt.Key_Escape);
            const installedRow = findChild(search, "searchRow-apps");
            tryVerify(() => installedRow.activeFocus);
            verify(!findChild(search, "searchRow-store").visible);
            keyClick(Qt.Key_Select);
            verifyPopup("storeDetailsPopup", "Open");
            keyClick(Qt.Key_Select);
            tryVerify(() => !store.dialogOpen);
            compare(scene.openedApp.ref, scene.ref);
            query.clear();
            search.visible = false;
            store.visible = true;
        }

        function test_installUpdateOpenAndUninstall() {
            focusCard();
            keyClick(Qt.Key_Select);
            focusedAction("Install");
            keyClick(Qt.Key_Select);
            compare(scene.requests[0], ["install", scene.appId, "", ""]);
            compare(store.job.progress, 42);
            verify(store.busy);

            scene.installed = [{ id: scene.appId, ref: scene.ref, scope: "user",
                origin: "flathub", update: true }];
            finish("completed", "Installed");
            compare(scene.refreshes, 1);
            focusedAction("Open");
            keyClick(Qt.Key_Right);
            focusedAction("Update");
            keyClick(Qt.Key_Select);
            compare(scene.requests[1], ["update", scene.appId, "user", scene.ref]);

            scene.installed = [Object.assign({}, scene.installed[0], { update: false })];
            finish("completed", "Updated");
            focusedAction("Close");
            keyClick(Qt.Key_Left);
            focusedAction("Uninstall");
            keyClick(Qt.Key_Select);
            const confirmation = verifyPopup("storeConfirmPopup", "Keep app");
            keyClick(Qt.Key_Back);
            tryCompare(confirmation, "visible", false);
            focusedAction("Uninstall");
            keyClick(Qt.Key_Left);
            keyClick(Qt.Key_Select);
            tryVerify(() => !store.dialogOpen);
            compare(scene.openedApp.ref, scene.ref);
            focusedAction("VacuumTube");

            keyClick(Qt.Key_Select);
            keyClick(Qt.Key_Right);
            keyClick(Qt.Key_Select);
            focusedAction("Keep app");
            keyClick(Qt.Key_Right);
            keyClick(Qt.Key_Select);
            compare(scene.requests[2], ["uninstall", scene.appId, "user", scene.ref]);
            scene.installed = [];
            finish("completed", "Uninstalled");
            keyClick(Qt.Key_Back);
            focusedAction("VacuumTube");
        }

        function test_setupAndCancelThenRetry() {
            scene.remotes = ["system"];
            store.refresh();
            focusCard();
            keyClick(Qt.Key_Select);
            keyClick(Qt.Key_Select);
            focusedAction("Back");
            keyClick(Qt.Key_Escape);
            focusedAction("Install");
            compare(scene.requests.length, 0);
            keyClick(Qt.Key_Select);
            keyClick(Qt.Key_Right);
            focusedAction("Enable and install");
            keyClick(Qt.Key_Select);
            compare(scene.requests[0], ["install-with-setup", scene.appId, "", ""]);
            keyClick(Qt.Key_Right);
            focusedAction("Cancel transaction");
            keyClick(Qt.Key_Select);
            compare(scene.requests[1], ["cancel", "job"]);
            finish("cancelled", "Cancelled");
            focusedAction("Retry");
            keyClick(Qt.Key_Select);
            compare(scene.requests[2], scene.requests[0]);
            finish("failed", "No space left");
            keyClick(Qt.Key_Back);
            focusedAction("VacuumTube");
        }

        function test_activation_data() {
            return [
                { tag: "OK", key: Qt.Key_Select, pressOnly: true },
                { tag: "Enter", key: Qt.Key_Enter },
                { tag: "Return", key: Qt.Key_Return },
                { tag: "mouse", key: 0 }
            ];
        }

        function test_activation(data) {
            const card = focusCard();
            if (data.pressOnly) {
                keyPress(data.key);
                tryVerify(() => store.dialogOpen, 250);
                keyRelease(data.key);
            } else if (data.key) {
                keyClick(data.key);
            } else {
                store.focusFirst();
                verify(!card.activeFocus);
                mouseClick(card, 40, 40);
            }
            const popup = verifyPopup("storeDetailsPopup", "Install");
            compare(scene.detailsRequests, 1);
            compare(store.selected.id, scene.appId);
            keyClick(Qt.Key_Escape);
            tryCompare(popup, "visible", false);
            tryVerify(() => card.activeFocus);
        }
    }
}
