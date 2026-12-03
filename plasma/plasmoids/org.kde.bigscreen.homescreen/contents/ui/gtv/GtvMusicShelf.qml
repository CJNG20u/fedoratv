// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
pragma ComponentBehavior: Bound
import QtQuick

FocusScope {
    id: shelf
    required property string title
    required property var entries
    required property real sideMargin
    required property real unit
    required property var artworkFor
    property bool loadArtwork: true
    readonly property bool compact: entries.length > 0 && entries.every(entry => entry.kind === "song")
    readonly property real tileWidth: (compact ? 255 : 172) * unit
    readonly property real tileHeight: (compact ? 79 : 224) * unit
    readonly property alias currentIndex: rail.currentIndex
    signal selected(var entry, int index)
    signal seeAll()
    signal moveVertical(int direction)
    height: 39 * unit + rail.height

    Text {
        anchors.left: parent.left
        anchors.leftMargin: shelf.sideMargin
        height: 35 * shelf.unit
        verticalAlignment: Text.AlignVCenter
        text: shelf.title
        color: "#eef4ff"
        font.pixelSize: 24 * shelf.unit
        font.weight: Font.DemiBold
    }

    GtvTab {
        id: allButton
        objectName: "musicSeeAll"
        anchors.right: parent.right
        anchors.rightMargin: shelf.sideMargin
        height: 33 * shelf.unit
        text: i18n("See all")
        onActivated: shelf.seeAll()
        Keys.onLeftPressed: rail.forceActiveFocus()
        Keys.onUpPressed: shelf.moveVertical(-1)
        Keys.onDownPressed: shelf.moveVertical(1)
    }

    ListView {
        id: rail
        anchors.left: parent.left
        anchors.right: parent.right
        y: 39 * shelf.unit
        height: shelf.tileHeight + 8 * shelf.unit
        leftMargin: shelf.sideMargin
        rightMargin: shelf.sideMargin
        orientation: ListView.Horizontal
        spacing: 13 * shelf.unit
        cacheBuffer: 0
        reuseItems: true
        clip: true
        focus: true
        keyNavigationEnabled: true
        boundsBehavior: Flickable.StopAtBounds
        model: shelf.entries
        Keys.onUpPressed: shelf.moveVertical(-1)
        Keys.onDownPressed: shelf.moveVertical(1)
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Right && currentIndex === count - 1) {
                allButton.forceActiveFocus();
                event.accepted = true;
            } else {
                event.accepted = false;
            }
        }
        delegate: GtvMusicCard {
            required property int index
            required property var modelData
            width: shelf.tileWidth
            height: modelData.kind === "song" ? 79 * shelf.unit : shelf.tileHeight
            y: 4 * shelf.unit
            unit: shelf.unit
            entry: modelData
            artwork: shelf.loadArtwork ? shelf.artworkFor(modelData.art) : ""
            onPointerSelected: rail.currentIndex = index
            onActivated: shelf.selected(modelData, index)
        }
    }
}
