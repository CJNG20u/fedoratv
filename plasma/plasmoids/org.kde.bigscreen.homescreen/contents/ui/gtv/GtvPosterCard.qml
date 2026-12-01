// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
// Google TV-style 16:9 poster card for the "Top picks for you" row.
// Rounded artwork (12px), small streaming-app badge in the bottom-right corner,
// title shown under the card only while focused.
// OK = activated(), Menu key / long press = menuRequested().

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtQuick.Controls as QQC2
import Qt5Compat.GraphicalEffects as GE
import org.kde.kirigami as Kirigami

Item {
    id: card

    signal activated()
    signal menuRequested()

    property string subtitle
    property real progress: -1
    readonly property alias hovered: pointer.hovered
    property string title
    property url artSource
    property var badgeIcon             // icon name of the app that opens it
    property real cardWidth: 320 * u
    readonly property real cardHeight: Math.round(cardWidth * 9 / 16)
    readonly property real padTop: cardHeight * 0.04 + 8 * u
    readonly property real labelArea: 44 * u

    readonly property real u: Math.max(0.6, Screen.height / 1080)
    readonly property bool focused: activeFocus

    width: cardWidth
    height: padTop + cardHeight + labelArea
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
            card.activated();
            break;
        case Qt.Key_Menu:
        case Qt.Key_Context1:
            event.accepted = true;
            card.menuRequested();
            break;
        default:
            event.accepted = false;
        }
    }

    Item {
        id: tile
        y: card.padTop
        width: card.cardWidth
        height: card.cardHeight
        scale: card.focused ? 1.07 : 1.0
        Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

        Kirigami.ShadowedRectangle {
            anchors.fill: parent
            radius: 12 * card.u
            color: "#1c1f26"
            shadow.size: card.focused ? 22 * card.u : 6 * card.u
            shadow.yOffset: card.focused ? 8 * card.u : 2 * card.u
            shadow.color: Qt.rgba(0, 0, 0, card.focused ? 0.55 : 0.3)
        }

        Image {
            id: art
            anchors.fill: parent
            source: card.artSource
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize.width: 640
            visible: false
        }
        Rectangle {
            id: artMask
            anchors.fill: parent
            radius: 12 * card.u
            visible: false
        }
        GE.OpacityMask {
            anchors.fill: parent
            source: art
            maskSource: artMask
            opacity: art.status === Image.Ready ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 250 } }
        }

        // Title fallback while artwork loads or if it is missing
        QQC2.Label {
            anchors {
                left: parent.left
                right: parent.right
                bottom: parent.bottom
                margins: 18 * card.u
            }
            visible: art.status !== Image.Ready
            text: card.title
            color: "white"
            font.pixelSize: 24 * card.u
            font.weight: Font.DemiBold
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
        }

        // 1px glass edge (replaced by the focus ring when focused)
        Rectangle {
            anchors.fill: parent
            radius: 12 * card.u
            color: "transparent"
            border.width: 1
            border.color: Qt.rgba(1, 1, 1, 0.12)
            visible: !card.focused
        }

        // Streaming app badge
        Rectangle {
            visible: !!card.badgeIcon
            anchors {
                right: parent.right
                bottom: parent.bottom
                margins: 10 * card.u
            }
            width: 38 * card.u
            height: width
            radius: width / 2
            color: Qt.rgba(0.04, 0.05, 0.07, 0.78)
            border.width: 1
            border.color: Qt.rgba(1, 1, 1, 0.22)
            Kirigami.Icon {
                anchors.centerIn: parent
                width: parent.width * 0.62
                height: width
                source: card.badgeIcon ?? ""
            }
        }

        Rectangle {
            visible: card.progress >= 0
            x: 10 * card.u
            width: parent.width - 2 * x
            y: parent.height - 8 * card.u
            height: 4 * card.u
            radius: height / 2
            color: "#66000000"
            Rectangle {
                width: parent.width * Math.max(0, card.progress)
                height: parent.height
                radius: parent.radius
                color: "white"
            }
        }

        // 2.5px white focus ring, offset from the artwork
        Rectangle {
            anchors.fill: parent
            anchors.margins: -4 * card.u
            radius: 12 * card.u + 4 * card.u
            color: "transparent"
            border.width: 2.5 * card.u
            border.color: "#FFFFFF"
            visible: card.focused
        }
    }

    QQC2.Label {
        anchors {
            left: tile.left
            right: tile.right
            top: tile.bottom
            topMargin: 16 * card.u
        }
        visible: card.focused || card.progress >= 0
        text: [card.title, card.subtitle].filter(Boolean).join("  ·  ")
        color: "white"
        font.pixelSize: 21 * card.u
        font.weight: Font.Medium
        elide: Text.ElideRight
        maximumLineCount: 1
    }

    HoverHandler { id: pointer }

    TapHandler {
        onTapped: {
            card.forceActiveFocus();
            card.activated();
        }
        onLongPressed: {
            card.forceActiveFocus();
            card.menuRequested();
        }
    }
}
