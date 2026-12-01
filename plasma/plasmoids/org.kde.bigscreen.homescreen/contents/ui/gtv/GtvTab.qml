// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
// Google TV-style top-bar pill, used inside the translucent nav pill groups.
// Active (selected page) or focused = solid #FFFFFF pill with #111111 text.
// Focused additionally gets scale 1.07, a 2.5px white ring (offset so it reads
// against the white fill) and a subtle shadow.

import QtQuick
import QtQuick.Window
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami

Item {
    id: tab

    signal activated()

    property string text
    property string iconName
    property bool selected: false
    // Icon-only pills (search) get a larger icon and a resting background
    readonly property bool iconOnly: text.length === 0 && iconName.length > 0
    property real iconSize: iconOnly ? implicitHeight * 0.5 : 30 * u
    readonly property bool lit: focused || selected

    readonly property real u: Math.max(0.6, Screen.height / 1080)
    readonly property bool focused: activeFocus

    implicitHeight: 52 * u
    implicitWidth: iconOnly ? implicitHeight
                            : label.implicitWidth + 44 * u + (iconName.length > 0 ? iconSize + 10 * u : 0)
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
            tab.activated();
            break;
        default:
            event.accepted = false;
        }
    }

    Kirigami.ShadowedRectangle {
        id: pill
        anchors.fill: parent
        radius: height / 2
        color: tab.lit ? "#FFFFFF" : "transparent"
        shadow.size: tab.focused ? 18 * tab.u : 0
        shadow.yOffset: tab.focused ? 6 * tab.u : 0
        shadow.color: Qt.rgba(0, 0, 0, 0.45)
        scale: tab.activeFocus ? 1.07 : 1.0
        Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
        Behavior on color { ColorAnimation { duration: 150 } }

        // Focus ring
        Rectangle {
            anchors.fill: parent
            anchors.margins: -4 * tab.u
            radius: height / 2
            color: "transparent"
            border.width: 2.5 * tab.u
            border.color: "#FFFFFF"
            visible: tab.focused
        }

        Row {
            anchors.centerIn: parent
            spacing: 10 * tab.u

            Kirigami.Icon {
                id: icon
                visible: tab.iconName.length > 0
                width: tab.iconSize
                height: width
                anchors.verticalCenter: parent.verticalCenter
                source: tab.iconName
                color: tab.lit ? "#111111" : "white"
                isMask: true
            }
            QQC2.Label {
                id: label
                visible: tab.text.length > 0
                anchors.verticalCenter: parent.verticalCenter
                text: tab.text
                font.pixelSize: 24 * tab.u
                font.weight: tab.lit ? Font.DemiBold : Font.Medium
                color: tab.lit ? "#111111" : Qt.rgba(1, 1, 1, 0.82)
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        onClicked: {
            tab.forceActiveFocus(Qt.MouseFocusReason);
            tab.activated();
        }
    }
}
