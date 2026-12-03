// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import Qt5Compat.GraphicalEffects as GE
import org.kde.bigscreen as Bigscreen
import org.kde.kirigami as Kirigami
import "music.js" as Music

QQC2.Popup {
    id: playerView

    property var track: null
    property url artwork
    property url backdropArtwork
    property real position: 0
    property real duration: 0
    property real volume: 1
    property bool playing: false
    property bool canPlay: false
    property bool canSeek: false
    property bool shuffle: false
    property string repeatMode: "None"
    property bool failed: false
    property string statusMessage
    signal togglePlayback()
    signal stepRequested(int direction)
    signal seekRequested(real value)
    signal volumeRequested(real value)
    signal shuffleRequested()
    signal repeatRequested()
    signal lyricsRequested(var song, var done, var isCurrent)

    readonly property real u: Math.max(0.35, Math.min(width / 1280, height / 720))
    readonly property string trackId: track?.id ?? ""
    property bool lyricsOpen: false
    property var lyrics: null
    property string lyricsStatus
    property int lyricsRequest: 0
    readonly property int activeLyric: lyricsOpen ? Music.lyricIndex(lyrics, position) : -1

    objectName: "musicNowPlaying"
    anchors.centerIn: parent
    width: parent?.width ?? 0
    height: parent?.height ?? 0
    padding: 0
    modal: true
    focus: true
    closePolicy: QQC2.Popup.NoAutoClose

    function time(ms) {
        const seconds = Math.max(0, Math.floor(ms / 1000));
        const minutes = Math.floor(seconds / 60);
        return minutes + ":" + String(seconds % 60).padStart(2, "0");
    }

    function fetchLyrics() {
        const request = ++lyricsRequest;
        lyrics = null;
        lyricsList.positionViewAtBeginning();
        lyricsStatus = i18n("Loading lyrics…");
        const isCurrent = () => request === lyricsRequest && lyricsOpen;
        lyricsRequested(track, (error, result) => {
            if (!isCurrent()) {
                return;
            }
            lyrics = result;
            lyricsStatus = result ? "" : error ? i18n("Couldn’t check for lyrics. Try again later.")
                : i18n("Lyrics unavailable");
        }, isCurrent);
    }

    function openLyrics() {
        lyricsOpen = true;
        closeLyricsButton.forceActiveFocus();
        fetchLyrics();
    }

    function closeLyrics() {
        lyricsRequest++;
        lyricsOpen = false;
        lyrics = null;
        lyricsButton.forceActiveFocus();
    }

    function goBack() {
        if (lyricsOpen) {
            closeLyrics();
        } else {
            close();
        }
    }

    function followLyric() {
        if (activeLyric >= 0) {
            lyricsList.positionViewAtIndex(activeLyric, ListView.Center);
        } else {
            lyricsList.positionViewAtBeginning();
        }
    }

    onTrackIdChanged: if (lyricsOpen && trackId) fetchLyrics()
    onActiveLyricChanged: if (lyricsOpen) Qt.callLater(followLyric)
    onOpened: (playButton.enabled ? playButton : backButton).forceActiveFocus()
    onAboutToHide: if (lyricsOpen) closeLyrics()
    Bigscreen.BackHandler.enabled: playerView.opened
    Bigscreen.BackHandler.onActivated: playerView.goBack()

    enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 220 } }
    exit: Transition { NumberAnimation { property: "opacity"; to: 0; duration: 150 } }

    component PlayerButton: QQC2.Button {
        id: button
        property string glyph
        property bool primary: false
        property bool selected: false
        implicitWidth: Math.max((primary ? 60 : 45) * playerView.u, contentItem.implicitWidth + 22 * playerView.u)
        implicitHeight: (primary ? 60 : 44) * playerView.u
        padding: 0
        focusPolicy: Qt.StrongFocus
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Select || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                event.accepted = true;
                if (!event.isAutoRepeat) {
                    button.clicked();
                }
            }
        }
        background: Rectangle {
            radius: height / 2
            color: button.primary ? (button.down ? "#b3d2ff" : "#eef4ff")
                : button.selected ? "#35527b" : button.hovered ? "#35435b" : "#242e41"
            border.width: button.activeFocus ? 2 * playerView.u : 0
            border.color: button.primary ? "#5a94ee" : "#e5efff"
            opacity: button.enabled ? 1 : 0.55
            Behavior on color { ColorAnimation { duration: 130 } }
        }
        contentItem: Item {
            implicitWidth: label.implicitWidth
            implicitHeight: label.implicitHeight
            Row {
                id: label
                spacing: 6 * playerView.u
                anchors.centerIn: parent
                Kirigami.Icon {
                    id: glyphIcon
                    anchors.verticalCenter: parent.verticalCenter
                    width: (button.primary ? 27 : 20) * playerView.u
                    height: width
                    visible: button.glyph !== "" && status !== Kirigami.Icon.Error
                    source: button.glyph
                    isMask: true
                    color: button.primary ? "#151f36" : "#edf3ff"
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: text !== ""
                    text: button.text || (!glyphIcon.visible ? button.Accessible.name : "")
                    color: button.primary ? "#151f36" : "#edf3ff"
                    font.pixelSize: 15 * playerView.u
                    font.weight: Font.DemiBold
                }
            }
        }
    }

    component PlayerSlider: QQC2.Slider {
        id: slider
        implicitHeight: 28 * playerView.u
        padding: 0
        focusPolicy: Qt.StrongFocus
        background: Rectangle {
            x: slider.leftPadding
            y: (slider.height - height) / 2
            width: slider.availableWidth
            height: 4 * playerView.u
            radius: height / 2
            color: "#4a566c"
            Rectangle {
                width: parent.width * slider.visualPosition
                height: parent.height
                radius: parent.radius
                color: "#a6c8ff"
            }
        }
        handle: Rectangle {
            x: slider.leftPadding + slider.visualPosition * (slider.availableWidth - width)
            y: (slider.height - height) / 2
            width: (slider.activeFocus || slider.pressed ? 14 : 8) * playerView.u
            height: width
            radius: width / 2
            color: "#f6faff"
            border.color: "#7cacf9"
            border.width: slider.activeFocus ? 2 * playerView.u : 0
            visible: slider.enabled
        }
    }

    background: Rectangle {
        color: "#101726"
        clip: true
        // Render the blur on a small, fixed-size texture and scale the result.
        Item {
            id: ambient
            readonly property bool software: GraphicsInfo.api === GraphicsInfo.Software
            readonly property int decodeSize: software ? 24 : 192
            width: 384
            height: width * playerView.height / Math.max(1, playerView.width)
            scale: playerView.width / width
            transformOrigin: Item.TopLeft
            opacity: ambientImage.status === Image.Ready ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 240 } }
            Image {
                id: ambientImage
                anchors.fill: parent
                visible: ambient.software
                asynchronous: true
                source: playerView.visible ? playerView.backdropArtwork : ""
                fillMode: Image.PreserveAspectCrop
                sourceSize: Qt.size(ambient.decodeSize, ambient.decodeSize)
            }
            GE.FastBlur {
                anchors.fill: parent
                source: ambientImage
                visible: !ambient.software && ambient.opacity > 0
                radius: 48
                cached: true
            }
        }
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: "#83131b30" }
                GradientStop { position: 0.56; color: "#b8152033" }
                GradientStop { position: 1; color: "#f0101726" }
            }
        }
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0; color: "#080c1220" }
                GradientStop { position: 0.65; color: "#14101622" }
                GradientStop { position: 1; color: "#ef090d17" }
            }
        }
    }

    contentItem: Item {
        id: surface
        Keys.onBackPressed: playerView.goBack()
        Keys.onEscapePressed: playerView.goBack()

        Row {
            id: header
            anchors.top: parent.top
            anchors.left: body.left
            anchors.topMargin: 33 * playerView.u
            spacing: 16 * playerView.u
            PlayerButton {
                id: backButton
                objectName: "musicBack"
                glyph: "go-previous"
                text: playerView.lyricsOpen ? i18n("Player") : i18n("Back")
                KeyNavigation.down: seek.enabled ? seek : playButton.enabled ? playButton : lyricsButton
                KeyNavigation.right: playerView.lyricsOpen ? closeLyricsButton : null
                onClicked: playerView.goBack()
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: i18n("Now playing")
                color: "#c7d7ee"
                font.pixelSize: 18 * playerView.u
                font.weight: Font.Medium
            }
        }

        Item {
            id: body
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 66 * playerView.u
            anchors.rightMargin: 66 * playerView.u
            anchors.top: header.bottom
            anchors.bottom: deck.top
            anchors.topMargin: 24 * playerView.u
            anchors.bottomMargin: 23 * playerView.u

            Rectangle {
                id: coverFrame
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(body.width * 0.43, body.height, 384 * playerView.u)
                height: width
                radius: 16 * playerView.u
                color: "#25334b"
                border.color: "#62718b"
                border.width: playerView.u
                Text {
                    objectName: "musicArtworkFallback"
                    anchors.centerIn: parent
                    font.pixelSize: parent.width * 0.29
                    text: "♫"
                    color: "#98b2da"
                    visible: cover.status !== Image.Ready
                }
                Image {
                    id: cover
                    objectName: "musicArtwork"
                    anchors.fill: parent
                    anchors.margins: 5 * playerView.u
                    source: playerView.visible ? playerView.artwork : ""
                    asynchronous: true
                    fillMode: Image.PreserveAspectFit
                    sourceSize.width: 1600
                    sourceSize.height: 1600
                    opacity: status === Image.Ready ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 200 } }
                }
            }

            Item {
                id: details
                anchors.left: coverFrame.right
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.leftMargin: 48 * playerView.u

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width
                    visible: !playerView.lyricsOpen
                    spacing: 11 * playerView.u
                    Text {
                        width: parent.width
                        text: playerView.track?.name || ""
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        maximumLineCount: 3
                        elide: Text.ElideRight
                        color: "#f4f7ff"
                        font.pixelSize: 51 * playerView.u
                        font.weight: Font.DemiBold
                    }
                    Text {
                        width: parent.width
                        visible: text !== ""
                        text: playerView.track?.artist || ""
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: "#cfdef3"
                        font.pixelSize: 26 * playerView.u
                    }
                    Text {
                        width: parent.width
                        visible: text !== ""
                        text: playerView.track?.album || ""
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: "#aebfd8"
                        font.pixelSize: 20 * playerView.u
                    }
                    Text {
                        width: parent.width
                        visible: text !== ""
                        text: playerView.statusMessage
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        maximumLineCount: 3
                        elide: Text.ElideRight
                        color: playerView.failed ? "#ffd2c2" : "#c0d6fa"
                        font.pixelSize: 16 * playerView.u
                    }
                }

                Rectangle {
                    id: lyricsPanel
                    objectName: "musicLyricsPanel"
                    anchors.fill: parent
                    visible: playerView.lyricsOpen
                    radius: 18 * playerView.u
                    color: "#cf152035"
                    border.color: "#52627f"

                    Text {
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.margins: 22 * playerView.u
                        text: i18n("Lyrics")
                        color: "#eef4ff"
                        font.pixelSize: 24 * playerView.u
                        font.weight: Font.DemiBold
                    }
                    PlayerButton {
                        id: closeLyricsButton
                        objectName: "musicCloseLyrics"
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.margins: 12 * playerView.u
                        text: i18n("Close")
                        KeyNavigation.left: backButton
                        KeyNavigation.down: lyricsList.count > 0 ? lyricsList : lyricsButton
                        onClicked: playerView.closeLyrics()
                    }
                    Text {
                        objectName: "musicLyricsStatus"
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: closeLyricsButton.bottom
                        anchors.margins: 22 * playerView.u
                        visible: text !== ""
                        text: playerView.lyricsStatus
                        color: "#c7d7ee"
                        wrapMode: Text.Wrap
                        font.pixelSize: 21 * playerView.u
                    }
                    ListView {
                        id: lyricsList
                        objectName: "musicLyricsLines"
                        anchors.top: closeLyricsButton.bottom
                        anchors.bottom: parent.bottom
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.margins: 14 * playerView.u
                        clip: true
                        spacing: 3 * playerView.u
                        activeFocusOnTab: visible && count > 0
                        keyNavigationEnabled: false
                        boundsBehavior: Flickable.StopAtBounds
                        model: playerView.lyrics?.lines || []
                        QQC2.ScrollBar.vertical: QQC2.ScrollBar {}
                        Keys.onUpPressed: {
                            if (atYBeginning) {
                                closeLyricsButton.forceActiveFocus();
                            } else {
                                contentY = Math.max(originY, contentY - 48 * playerView.u);
                            }
                        }
                        Keys.onDownPressed: {
                            if (atYEnd) {
                                lyricsButton.forceActiveFocus();
                            } else {
                                contentY = Math.min(originY + contentHeight - height, contentY + 48 * playerView.u);
                            }
                        }
                        Keys.onLeftPressed: closeLyricsButton.forceActiveFocus()
                        delegate: Rectangle {
                            id: line
                            required property var modelData
                            required property int index
                            readonly property bool current: index === playerView.activeLyric
                            width: ListView.view.width - 8 * playerView.u
                            height: lyricText.implicitHeight + 14 * playerView.u
                            radius: 8 * playerView.u
                            color: current ? "#324b72" : "transparent"
                            Behavior on color { ColorAnimation { duration: 170 } }
                            Text {
                                id: lyricText
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.margins: 10 * playerView.u
                                text: line.modelData.text
                                textFormat: Text.PlainText
                                wrapMode: Text.Wrap
                                font.pixelSize: 22 * playerView.u
                                font.weight: line.current ? Font.DemiBold : Font.Normal
                                color: line.current ? "#ffffff" : "#c0cfe6"
                            }
                        }
                        Rectangle {
                            parent: lyricsList
                            anchors.fill: parent
                            color: "transparent"
                            radius: 9 * playerView.u
                            border.color: "#97baf5"
                            border.width: lyricsList.activeFocus ? 2 * playerView.u : 0
                            z: 1
                        }
                    }
                }
            }
        }

        Rectangle {
            id: deck
            anchors.left: body.left
            anchors.right: body.right
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 31 * playerView.u
            height: 128 * playerView.u
            color: "#e1182133"
            radius: 20 * playerView.u
            border.color: "#4d5c77"

            Text {
                id: elapsed
                anchors.left: parent.left
                anchors.leftMargin: 20 * playerView.u
                anchors.verticalCenter: seek.verticalCenter
                text: playerView.time(seek.pressed ? seek.value : playerView.position)
                color: "#edf3ff"
                font.pixelSize: 15 * playerView.u
            }
            Text {
                id: total
                anchors.right: parent.right
                anchors.rightMargin: 20 * playerView.u
                anchors.verticalCenter: seek.verticalCenter
                text: playerView.time(playerView.duration)
                color: "#b8c8e3"
                font.pixelSize: 15 * playerView.u
            }
            PlayerSlider {
                id: seek
                objectName: "musicSeek"
                anchors.left: elapsed.right
                anchors.right: total.left
                anchors.top: parent.top
                anchors.topMargin: 10 * playerView.u
                anchors.leftMargin: 14 * playerView.u
                anchors.rightMargin: 14 * playerView.u
                to: Math.max(1, playerView.duration)
                stepSize: 5000
                enabled: playerView.canSeek
                Accessible.name: i18n("Playback progress")
                Binding on value {
                    when: !seek.pressed
                    value: playerView.position
                    restoreMode: Binding.RestoreNone
                }
                onMoved: playerView.seekRequested(value)
                KeyNavigation.up: playerView.lyricsOpen ? closeLyricsButton : backButton
                KeyNavigation.down: playButton.enabled ? playButton : lyricsButton
            }

            Row {
                id: controls
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.horizontalCenterOffset: -62 * playerView.u
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 14 * playerView.u
                spacing: 8 * playerView.u

                PlayerButton {
                    id: previousButton
                    objectName: "musicPrevious"
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: "media-skip-backward"
                    Accessible.name: i18n("Previous track")
                    KeyNavigation.left: backButton
                    KeyNavigation.right: playButton
                    KeyNavigation.up: seek.enabled ? seek : backButton
                    onClicked: playerView.stepRequested(-1)
                }
                PlayerButton {
                    id: playButton
                    objectName: "musicPlayPause"
                    primary: true
                    glyph: playerView.playing ? "media-playback-pause" : playerView.failed ? "view-refresh" : "media-playback-start"
                    Accessible.name: playerView.playing ? i18n("Pause") : playerView.failed ? i18n("Retry") : i18n("Play")
                    enabled: playerView.canPlay
                    KeyNavigation.left: previousButton
                    KeyNavigation.right: nextButton
                    KeyNavigation.up: seek.enabled ? seek : backButton
                    onClicked: playerView.togglePlayback()
                }
                PlayerButton {
                    id: nextButton
                    objectName: "musicNext"
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: "media-skip-forward"
                    Accessible.name: i18n("Next track")
                    KeyNavigation.left: playButton
                    KeyNavigation.right: shuffleButton
                    KeyNavigation.up: seek.enabled ? seek : backButton
                    onClicked: playerView.stepRequested(1)
                }
                PlayerButton {
                    id: shuffleButton
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: "media-playlist-shuffle"
                    text: i18n("Shuffle")
                    selected: playerView.shuffle
                    Accessible.checkable: true
                    Accessible.checked: selected
                    KeyNavigation.left: nextButton
                    KeyNavigation.right: repeatButton
                    KeyNavigation.up: seek.enabled ? seek : backButton
                    onClicked: playerView.shuffleRequested()
                }
                PlayerButton {
                    id: repeatButton
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: playerView.repeatMode === "Track" ? "media-playlist-repeat-song" : "media-playlist-repeat"
                    text: playerView.repeatMode === "Track" ? i18n("Repeat song") : i18n("Repeat")
                    Accessible.name: playerView.repeatMode === "Track" ? i18n("Repeat song")
                        : playerView.repeatMode === "Playlist" ? i18n("Repeat queue") : i18n("Repeat off")
                    selected: playerView.repeatMode !== "None"
                    KeyNavigation.left: shuffleButton
                    KeyNavigation.right: lyricsButton
                    KeyNavigation.up: seek.enabled ? seek : backButton
                    onClicked: playerView.repeatRequested()
                }
                PlayerButton {
                    id: lyricsButton
                    objectName: "musicLyricsButton"
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: "format-justify-left"
                    text: i18n("Lyrics")
                    KeyNavigation.left: repeatButton
                    KeyNavigation.right: volumeSlider.enabled ? volumeSlider : null
                    KeyNavigation.up: playerView.lyricsOpen ? closeLyricsButton : seek.enabled ? seek : backButton
                    onClicked: playerView.lyricsOpen ? playerView.closeLyrics() : playerView.openLyrics()
                }
            }

            Row {
                anchors.right: parent.right
                anchors.rightMargin: 20 * playerView.u
                anchors.verticalCenter: controls.verticalCenter
                spacing: 9 * playerView.u
                Kirigami.Icon {
                    id: volumeIcon
                    anchors.verticalCenter: parent.verticalCenter
                    width: 20 * playerView.u
                    height: width
                    source: playerView.volume > 0 ? "audio-volume-medium" : "audio-volume-muted"
                    isMask: true
                    color: "#d0def4"
                    visible: status !== Kirigami.Icon.Error
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !volumeIcon.visible
                    text: i18n("Volume")
                    color: "#d0def4"
                    font.pixelSize: 15 * playerView.u
                }
                PlayerSlider {
                    id: volumeSlider
                    objectName: "musicVolume"
                    anchors.verticalCenter: parent.verticalCenter
                    width: 80 * playerView.u
                    stepSize: 0.05
                    enabled: playerView.canPlay
                    Accessible.name: i18n("Volume")
                    Binding on value {
                        when: !volumeSlider.pressed
                        value: playerView.volume
                        restoreMode: Binding.RestoreNone
                    }
                    onMoved: playerView.volumeRequested(value)
                    KeyNavigation.left: lyricsButton
                    KeyNavigation.up: seek.enabled ? seek : backButton
                }
            }
        }
    }
}
