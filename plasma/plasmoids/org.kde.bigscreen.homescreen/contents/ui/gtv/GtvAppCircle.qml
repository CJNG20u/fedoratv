// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
// Google TV-style circular app tile for "Your apps": 88px circle with a glass
// edge and soft icon glow; focused = 1.12x scale + crisp 2.5px white ring,
// and the app name fades in underneath.

import QtQuick
import QtQuick.Window
import QtQuick.Controls as QQC2
import Qt5Compat.GraphicalEffects as GE
import org.kde.kirigami as Kirigami

Item {
    id: tile

    signal activated()
    signal menuRequested()     // Menu key / long press

    property string text
    property var iconSource
    property real diameter: 88 * u

    readonly property real u: Math.max(0.6, Screen.height / 1080)
    readonly property bool focused: activeFocus
    // Room for the 1.12x scale + ring above, and the name below
    readonly property real padTop: diameter * 0.06 + 8 * u
    readonly property real labelArea: 44 * u

    width: diameter * 1.12 + 8 * u
    height: padTop + diameter + labelArea
    z: focused ? 10 : 0
    activeFocusOnTab: true

    Keys.onPressed: (event) => {
        if (event.isAutoRepeat) {
            return;
        }
        switch (event.key) {
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Select:
        case Qt.Key_Space:
            event.accepted = true;
            tile.activated();
            break;
        case Qt.Key_Menu:
        case Qt.Key_Context1:
            event.accepted = true;
            tile.menuRequested();
            break;
        default:
            event.accepted = false;
        }
    }

    Kirigami.ImageColors {
        id: iconColors
        source: tile.iconSource ?? ""
    }
    readonly property color accent: iconColors.dominant.a > 0 ? iconColors.dominant : "#3c4043"

    Kirigami.ShadowedRectangle {
        id: circle
        anchors.horizontalCenter: parent.horizontalCenter
        y: tile.padTop
        width: tile.diameter
        height: width
        radius: width / 2
        color: Qt.tint("#1c1f26", Qt.rgba(tile.accent.r, tile.accent.g, tile.accent.b, tile.focused ? 0.45 : 0.28))
        Behavior on color { ColorAnimation { duration: 200 } }
        shadow.size: tile.focused ? 20 * tile.u : 6 * tile.u
        shadow.yOffset: tile.focused ? 6 * tile.u : 2 * tile.u
        shadow.color: Qt.rgba(0, 0, 0, tile.focused ? 0.5 : 0.3)
        scale: tile.focused ? 1.12 : 1.0
        Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

        // Soft radial glow behind the icon
        GE.RadialGradient {
            anchors.fill: parent
            anchors.margins: 1
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(Math.min(1, tile.accent.r * 1.4 + 0.15), Math.min(1, tile.accent.g * 1.4 + 0.15), Math.min(1, tile.accent.b * 1.4 + 0.15), 0.40) }
                GradientStop { position: 0.5; color: "transparent" }
            }
        }

        Kirigami.Icon {
            anchors.centerIn: parent
            width: Math.round(parent.width * 0.56)
            height: width
            source: tile.iconSource ?? ""
        }

        // Glass: top sheen + 1px edge (the focus ring replaces the edge)
        Rectangle {
            anchors.fill: parent
            radius: width / 2
            gradient: Gradient {
                GradientStop { position: 0.0;  color: Qt.rgba(1, 1, 1, 0.10) }
                GradientStop { position: 0.45; color: Qt.rgba(1, 1, 1, 0.0) }
            }
        }
        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: "transparent"
            border.width: 1
            border.color: Qt.rgba(1, 1, 1, 0.14)
            visible: !tile.focused
        }

        // Crisp 2.5px white focus ring
        Rectangle {
            anchors.fill: parent
            anchors.margins: -3.5 * tile.u
            radius: width / 2
            color: "transparent"
            border.width: 2.5 * tile.u
            border.color: "#FFFFFF"
            visible: tile.focused
        }
    }

    // Name only while focused, keeping the row clean
    QQC2.Label {
        anchors {
            horizontalCenter: parent.horizontalCenter
            top: circle.bottom
            topMargin: 16 * tile.u
        }
        width: 220 * tile.u
        horizontalAlignment: Text.AlignHCenter
        text: tile.text
        color: "white"
        font.pixelSize: 19 * tile.u
        font.weight: Font.Medium
        elide: Text.ElideRight
        maximumLineCount: 1
        opacity: tile.focused ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 150 } }
    }

    TapHandler {
        onTapped: {
            tile.forceActiveFocus();
            tile.activated();
        }
        onLongPressed: {
            tile.forceActiveFocus();
            tile.menuRequested();
        }
    }
}
