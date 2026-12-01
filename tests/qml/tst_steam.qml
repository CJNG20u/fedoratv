// SPDX-License-Identifier: MIT
import QtQuick
import QtQuick.Controls as Controls
import QtTest
import "../../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui/gtv" as Gtv

Item {
    id: scene
    width: 960
    height: 720
    readonly property real u: 1
    readonly property real cardW: 200
    readonly property real cardH: 112
    readonly property real sideMargin: 35
    readonly property real heroH: 440
    readonly property var steamRowTitles: ({ other: "Other Games" })
    property string launched: ""
    property string details: ""
    property Item returnFocus

    function i18n(message) { return message; }
    function fileUrl(path) { return path || ""; }
    function gameActionLabel(app) { return "Open"; }
    function loadSteamArtwork(app) {}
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

    Gtv.GtvSteamPage {
        id: page
        anchors.fill: parent
        host: scene
        commands: [{ id: "install", name: "Install Steam", run: () => {} }]
        rows: [{ key: "other", items: [{ id: "moonlight", name: "Moonlight" },
            { id: "minecraft", name: "Minecraft" }] }]
        metadata: ({})
    }
    Controls.Popup {
        id: popup
        modal: true
        focus: true
        width: 240
        height: 120
        onClosed: scene.returnFocus.forceActiveFocus()
    }

    TestCase {
        name: "SteamDashboard"
        when: windowShown

        function test_remoteLaunchDetailsAndDynamicPreview() {
            const hero = findChild(page, "steamHero");
            const row = findChild(page, "steamRow-other");
            verify(hero);
            verify(row);
            verify(page.focusFirst());
            compare(hero.current.title, "Moonlight");
            keyClick(Qt.Key_Down);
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
