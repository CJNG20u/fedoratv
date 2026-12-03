// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
pragma ComponentBehavior: Bound
import QtQuick
import org.kde.kirigami as Kirigami

GtvAppTile {
    id: card
    required property var entry
    required property real unit
    property url artwork
    readonly property bool song: entry.kind === "song"
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: entry.name

    Rectangle {
        anchors.fill: parent
        radius: 12 * card.unit
        color: card.activeFocus ? "#293d5b" : hover.hovered ? "#222e43" : "#182233"
        border.color: card.activeFocus ? "#e4eeff" : "#364359"
        border.width: (card.activeFocus ? 2.5 : 1) * card.unit
        Behavior on color { ColorAnimation { duration: 130 } }
    }

    HoverHandler { id: hover }

    Rectangle {
        id: cover
        x: 7 * card.unit
        y: card.song ? (card.height - height) / 2 : x
        width: card.song ? Math.min(height, 74 * card.unit) : card.width - 2 * x
        height: card.song ? card.height - 14 * card.unit : width
        radius: 7 * card.unit
        color: "#263650"

        Kirigami.Icon {
            anchors.centerIn: parent
            width: parent.width * 0.43
            height: width
            source: card.entry.kind === "artist" ? "system-users"
                : card.entry.kind === "playlist" ? "view-media-playlist" : "audio-x-generic"
            visible: art.status !== Image.Ready
            isMask: true
            color: "#a5bbdc"
        }
        Image {
            id: art
            anchors.fill: parent
            source: card.artwork
            sourceSize: Qt.size(384, 384)
            asynchronous: true
            fillMode: Image.PreserveAspectCrop
            clip: true
            opacity: status === Image.Ready ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 160 } }
        }
    }

    Column {
        x: card.song ? cover.x + cover.width + 10 * card.unit : cover.x + 3 * card.unit
        y: card.song ? (card.height - height) / 2 : cover.y + cover.height + 8 * card.unit
        width: card.width - x - (card.song && length.visible ? length.width + 18 * card.unit : 10 * card.unit)
        spacing: 4 * card.unit
        Text {
            width: parent.width
            text: card.entry.name
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: "#f2f6ff"
            font.pixelSize: 19 * card.unit
            font.weight: Font.DemiBold
        }
        Text {
            width: parent.width
            text: card.entry.artist || card.entry.secondary || card.entry.album
                || (card.entry.count === undefined ? "" : card.entry.kind === "artist"
                    ? i18n("%1 albums", card.entry.count) : i18n("%1 tracks", card.entry.count))
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: "#b8c8e0"
            font.pixelSize: 15 * card.unit
        }
    }

    Text {
        id: length
        anchors.right: parent.right
        anchors.rightMargin: 10 * card.unit
        anchors.verticalCenter: parent.verticalCenter
        visible: card.song && card.entry.duration > 0
        text: Math.floor(card.entry.duration / 60) + ":" + String(Math.floor(card.entry.duration % 60)).padStart(2, "0")
        color: "#b8c8e0"
        font.pixelSize: 14 * card.unit
    }
}
