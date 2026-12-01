// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT

import QtQuick
import QtTest
import "../../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui/gtv" as Gtv

Item {
    id: scene
    width: 850
    height: 350

    property int launches: 0
    property int heroClicks: 0
    property string route: ""

    Item {
        anchors.fill: parent
        TapHandler { onTapped: scene.heroClicks++ }
    }

    FocusScope {
        id: topBar
        width: parent.width
        height: 56
        z: 5
        MouseArea { anchors.fill: parent; z: -1 }

        Row {
            spacing: 8
            Repeater {
                id: tabs
                model: ["Search", "Home", "Live", "Apps", "Watchlist", "Home control", "Settings"]
                Gtv.GtvTab {
                    required property string modelData
                    text: modelData
                    Keys.onDownPressed: appTile.forceActiveFocus()
                    onActivated: scene.route = modelData
                }
            }
        }
    }

    Gtv.GtvAppTile {
        id: appTile
        x: 30; y: 105; width: 180; height: 100
        menuOnHold: true
        Keys.onUpPressed: tabs.itemAt(3).forceActiveFocus()
        onActivated: scene.launches++
        onMenuRequested: {
            menu.visible = true;
            menu.currentIndex = 0;
            menu.forceActiveFocus();
        }
    }

    ListView {
        id: menu
        x: 300; y: 100; width: 180; height: 100
        visible: false
        interactive: false
        keyNavigationEnabled: true
        model: ["Open", "Remove from Your Apps"]
        delegate: Item { width: 180; height: 40 }
        Keys.onEscapePressed: {
            visible = false;
            appTile.forceActiveFocus();
        }
    }

    TestCase {
        name: "NavigationInput"
        when: windowShown

        function init() {
            menu.visible = false;
            appTile.forceActiveFocus();
            scene.launches = 0;
            scene.heroClicks = 0;
            scene.route = "";
        }

        function test_shortPress_data() {
            return [
                { tag: "return", key: Qt.Key_Return },
                { tag: "enter", key: Qt.Key_Enter },
                { tag: "select", key: Qt.Key_Select },
                { tag: "space", key: Qt.Key_Space }
            ];
        }

        function test_shortPress(data) {
            keyPress(data.key);
            compare(scene.launches, 0);
            keyRelease(data.key);
            compare(scene.launches, 1);
            verify(!menu.visible);
        }

        function test_longPressAndBackWhileHeld() {
            keyPress(Qt.Key_Return);
            tryVerify(() => menu.activeFocus);
            compare(scene.launches, 0);
            keyClick(Qt.Key_Down);
            compare(menu.currentIndex, 1);
            keyClick(Qt.Key_Up);
            compare(menu.currentIndex, 0);
            keyClick(Qt.Key_Escape);
            verify(appTile.activeFocus);
            keyRelease(Qt.Key_Return);
            compare(scene.launches, 0);
            keyClick(Qt.Key_Return);
            compare(scene.launches, 1);
        }

        function test_longMousePress() {
            mousePress(appTile, 20, 20);
            tryVerify(() => menu.activeFocus);
            mouseRelease(appTile, 20, 20);
            compare(scene.launches, 0);
            keyClick(Qt.Key_Escape);
            verify(appTile.activeFocus);
        }

        function test_mouseNavigationCancelsPendingOk() {
            keyPress(Qt.Key_Return);
            mouseClick(tabs.itemAt(3));
            keyRelease(Qt.Key_Return);
            wait(550);
            compare(scene.route, "Apps");
            compare(scene.launches, 0);
            verify(!menu.visible);
        }

        function test_topBarClicksAndInputSwitch() {
            for (let i = 0; i < tabs.count; ++i) {
                const tab = tabs.itemAt(i);
                appTile.forceActiveFocus();
                mouseClick(tab);
                compare(scene.route, tab.text);
                verify(tab.activeFocus);
                compare(scene.heroClicks, 0);
                compare(scene.launches, 0);
            }
            mouseClick(topBar, topBar.width - 5, 10);
            compare(scene.heroClicks, 0);
            mouseClick(tabs.itemAt(3));
            keyClick(Qt.Key_Down);
            verify(appTile.activeFocus);
            keyClick(Qt.Key_Up);
            verify(tabs.itemAt(3).activeFocus);
            keyClick(Qt.Key_Return);
            compare(scene.route, "Apps");
            compare(scene.launches, 0);
        }
    }
}
