// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
// Google TV-style focusable card for Plasma Bigscreen (user-space override).
// Focus ring: scale 1.07 + 2.5px white border + subtle elevation shadow.

import QtQuick
import QtQuick.Layouts
import QtQuick.Window
import QtQuick.Controls as QQC2
import Qt5Compat.GraphicalEffects as GE
import org.kde.kirigami as Kirigami

GtvAppTile {
    id: card

    property string text
    property url artworkSource
    property bool fillArtwork: false
    property string statusLine
    property string subtitle
    property var iconSource            // icon name string or QIcon
    property real cardWidth: 280 * u
    property real cardHeight: 158 * u
    property bool showLabel: true
    // Glass look ("Your apps"): 1px rgba(255,255,255,0.14) edge highlight,
    // brighter top sheen and a soft radial glow behind the icon
    property bool glass: false
    // Room above the tile for the 1.07x focus scale + shadow
    property real padTop: cardHeight * 0.04 + 8 * u

    readonly property real u: Math.max(0.6, Screen.height / 1080)
    readonly property bool focused: activeFocus
    // Title + subtitle shown under the focused (scaled) card
    readonly property real labelArea: showLabel ? 68 * u : 0

    width: cardWidth
    height: padTop + cardHeight + labelArea
    z: focused ? 10 : 0
    activeFocusOnTab: true

    // Steam uses the theme accent and never starts an ImageColors worker.
    property bool dynamicColors: true
    Loader {
        id: colors
        objectName: "colorExtractor"
        active: card.dynamicColors
        sourceComponent: Kirigami.ImageColors {
            source: card.iconSource ?? ""
        }
    }
    readonly property color accent: colors.item?.dominant.a > 0 ? colors.item.dominant : "#3c4043"

    Kirigami.ShadowedRectangle {
        id: tile
        y: card.padTop
        width: card.cardWidth
        height: card.cardHeight
        radius: 14 * card.u
        color: Qt.tint("#1c1f26", Qt.rgba(card.accent.r, card.accent.g, card.accent.b, card.focused ? 0.5 : 0.25))
        Behavior on color { ColorAnimation { duration: 200 } }

        // 10-foot focus ring
        border.width: card.focused ? 2.5 * card.u : 0
        border.color: "#FFFFFF"

        // Subtle elevation
        shadow.size: card.focused ? 22 * card.u : 6 * card.u
        shadow.yOffset: card.focused ? 8 * card.u : 2 * card.u
        shadow.color: Qt.rgba(0, 0, 0, card.focused ? 0.5 : 0.3)

        scale: card.activeFocus ? 1.07 : 1.0
        Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

        // Soft inner glow behind the icon, tinted by the icon colour
        GE.RadialGradient {
            visible: card.glass
            anchors.centerIn: parent
            width: cardIcon.width * 2.2
            height: cardIcon.height * 1.9
            opacity: card.focused ? 1.0 : 0.75
            Behavior on opacity { NumberAnimation { duration: 200 } }
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(Math.min(1, card.accent.r * 1.4 + 0.15), Math.min(1, card.accent.g * 1.4 + 0.15), Math.min(1, card.accent.b * 1.4 + 0.15), 0.38) }
                GradientStop { position: 0.5; color: Qt.rgba(card.accent.r, card.accent.g, card.accent.b, 0.12) }
                GradientStop { position: 1.0; color: "transparent" }
            }
        }

        Kirigami.Icon {
            id: cardIcon
            visible: !artwork.visible
            anchors.centerIn: parent
            width: Math.round(Math.min(parent.height, parent.width) * 0.55)
            height: width
            source: card.iconSource ?? ""
        }

        Image {
            id: artwork
            anchors.fill: parent
            anchors.margins: card.fillArtwork ? 0 : 4 * card.u
            source: card.artworkSource
            asynchronous: true
            visible: status === Image.Ready
            fillMode: card.fillArtwork ? Image.PreserveAspectCrop : Image.PreserveAspectFit
            clip: card.fillArtwork
            sourceSize.width: Math.round(card.cardWidth * 2)
            sourceSize.height: Math.round(card.cardHeight * 2)
        }

        // Glass: top sheen fading down the tile ...
        Rectangle {
            visible: card.glass
            anchors.fill: parent
            radius: tile.radius
            gradient: Gradient {
                GradientStop { position: 0.0;  color: Qt.rgba(1, 1, 1, 0.08) }
                GradientStop { position: 0.35; color: Qt.rgba(1, 1, 1, 0.0) }
            }
        }
        // ... and a 1px edge highlight (the white focus ring replaces it when focused)
        Rectangle {
            visible: card.glass && !card.focused
            anchors.fill: parent
            radius: tile.radius
            color: "transparent"
            border.width: 1
            border.color: Qt.rgba(1, 1, 1, 0.14)
        }
        // Brighter 1px top edge, inset from the rounded corners
        Rectangle {
            visible: card.glass && !card.focused
            anchors {
                top: parent.top
                left: parent.left
                right: parent.right
                leftMargin: tile.radius
                rightMargin: tile.radius
            }
            height: 1
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.0) }
                GradientStop { position: 0.5; color: Qt.rgba(1, 1, 1, 0.22) }
                GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0.0) }
            }
        }
    }

    ColumnLayout {
        visible: card.showLabel
        anchors {
            left: tile.left
            right: tile.right
            top: tile.bottom
            topMargin: (card.focused ? 14 : 8) * card.u
        }
        spacing: 0

        QQC2.Label {
            Layout.fillWidth: true
            text: card.text
            textFormat: Text.PlainText
            color: card.focused ? "white" : "#bdc1c6"
            font.pixelSize: 22 * card.u
            font.weight: card.focused ? Font.DemiBold : Font.Normal
            elide: Text.ElideRight
            maximumLineCount: 1
        }
        QQC2.Label {
            Layout.fillWidth: true
            text: card.subtitle
            textFormat: Text.PlainText
            visible: (card.focused || card.statusLine.length > 0) && text.length > 0
            color: "#9aa0a6"
            font.pixelSize: 16 * card.u
            elide: Text.ElideRight
            maximumLineCount: 1
        }
        QQC2.Label {
            Layout.fillWidth: true
            text: card.statusLine
            textFormat: Text.PlainText
            visible: text.length > 0
            color: "#9aa0a6"
            font.pixelSize: 15 * card.u
            elide: Text.ElideRight
            maximumLineCount: 1
        }
    }
}
