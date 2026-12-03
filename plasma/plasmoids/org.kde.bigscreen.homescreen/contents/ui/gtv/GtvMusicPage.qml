// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Window
import org.kde.bigscreen as Bigscreen
import org.kde.kirigami as Kirigami
import "music.js" as Music

FocusScope {
    id: page

    required property Item popupHost
    required property real sideMargin
    required property real contentTop
    signal navigateUp()
    signal startBridge()
    readonly property bool dialogOpen: settings.opened || nowPlaying.opened || search.keyboardOpen
    readonly property real u: Math.max(0.6, Screen.height / 1080)
    readonly property bool connected: generation !== ""
    property string bridge: ""
    property string generation: ""
    property string notice: ""
    property string playbackError: ""
    property bool configuring: false
    property bool loading: false
    property int requestId: 0
    property string section: "recent"
    property var selections: []
    property var items: []
    property int offset: 0
    property bool songsByAlbum: false
    property bool more: false
    property var queue: []
    property var orderedQueue: []
    property int queueIndex: -1
    property bool shuffle: false
    property string repeatMode: "None"
    property bool scrobbled: false
    property bool mpris: false
    property bool seeking: false
    property bool raisedSeek: false
    property bool exchanging: false
    property int trackSerial: 0
    property bool startingTrack: false
    property Item returnFromPlayer: null
    readonly property var track: queue[queueIndex] || null
    readonly property var player: playback.item
    readonly property real trackDuration: player?.duration || (track?.duration || 0) * 1000

    function focusFirst() {
        settingsTab.forceActiveFocus();
        if (!bridge && !configuring) {
            configuring = true;
            startBridge();
        }
        return true;
    }

    function bridgeStarted(address) {
        configuring = false;
        if (!/^http:\/\/127\.0\.0\.1:[0-9]+\/[A-Za-z0-9_-]+$/.test(address)) {
            notice = i18n("Music service could not start.");
            return;
        }
        bridge = address;
        configuring = true;
        send({ action: "restore" }, (error, result) => {
            configuring = false;
            notice = error;
            if (result.generation) {
                generation = result.generation;
                mpris = result.mpris;
                load(true);
            }
        });
    }

    function send(data, done) {
        const xhr = new XMLHttpRequest();
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE) {
                return;
            }
            if (xhr.status === 0) {
                done(i18n("The local music service is unavailable."), {});
                return;
            }
            var payload;
            try {
                payload = JSON.parse(xhr.responseText);
            } catch (err) {
                done(i18n("The music service returned an invalid response."), {});
                return;
            }
            done(payload.error || "", payload);
        };
        xhr.open("POST", bridge + "/control");
        xhr.setRequestHeader("Content-Type", "application/json");
        xhr.send(JSON.stringify(data));
    }

    function configure(action) {
        if (!bridge || configuring) {
            return;
        }
        configuring = true;
        settings.message = i18n("Connecting…");
        const credentials = { action, url: server.text, username: username.text, password: password.text };
        send(credentials, (error, result) => {
            configuring = false;
            settings.message = error || (action === "test" ? i18n("Connection successful.")
                : result.persistent ? i18n("Saved in Secret Service.") : i18n("Connected for this session."));
            if (!error && action === "save") {
                resetPlayback();
                generation = result.generation;
                mpris = result.mpris;
                notice = settings.message;
                selections = [];
                load(true);
                password.clear();
                settings.close();
            }
        });
    }

    function disconnect() {
        if (!bridge || configuring) {
            return;
        }
        configuring = true;
        generation = "";
        requestId++;
        loading = false;
        items = [];
        selections = [];
        resetPlayback();
        server.clear();
        username.clear();
        password.clear();
        send({ action: "disconnect" }, (error, result) => {
            configuring = false;
            settings.message = error || (result.cleared ? i18n("Disconnected.")
                : i18n("Disconnected. Unlock Secret Service to remove the saved connection."));
            notice = settings.message;
        });
    }

    function resetPlayback() {
        trackSerial++;
        startingTrack = false;
        nowPlaying.close();
        if (player) {
            player.stop();
            player.source = "";
        }
        queueIndex = -1;
        queue = [];
        orderedQueue = [];
        playbackError = "";
    }

    function load(reset) {
        if (!connected || (!reset && loading)) {
            return;
        }
        const id = ++requestId;
        notice = "";
        if (reset) {
            offset = 0;
            songsByAlbum = false;
            items = [];
            more = false;
        }
        const selection = selections[selections.length - 1];
        if (section === "queue") {
            loading = false;
            items = queue;
            return;
        }
        if (!selection && section === "search" && !search.text.trim()) {
            loading = false;
            return;
        }
        const request = Music.request(section, offset, search.text.trim(), selection, songsByAlbum);
        loading = true;
        send(request, (error, result) => {
            if (id !== requestId) {
                return;
            }
            loading = false;
            notice = error;
            if (!error) {
                var data = Music.unpack(request, result);
                items = items.concat(data.items);
                more = data.paginated;
                offset = data.nextOffset ?? offset + Music.pageSize;
                songsByAlbum = data.byAlbum === true;
            }
        });
    }

    function switchSection(value) {
        section = value;
        selections = [];
        load(true);
        if (section === "search") {
            search.forceActiveFocus();
        }
    }

    function art(id) {
        return Music.mediaUrl(bridge, generation, "art", id);
    }

    function showNowPlaying(returnTo) {
        returnFromPlayer = returnTo;
        nowPlaying.open();
    }

    function choose(item, rowIndex) {
        if (item.kind !== "song") {
            selections = selections.concat([item]);
            load(true);
            up.forceActiveFocus();
            return;
        }
        if (section === "queue") {
            playAt(rowIndex);
        } else {
            const selected = Music.songQueue(items, rowIndex);
            if (selected.index < 0) {
                playbackError = i18n("The selected track is no longer in the list.");
                return;
            }
            orderedQueue = selected.songs;
            queue = shuffle ? Music.shuffleQueue(orderedQueue, selected.index, Math.random) : orderedQueue;
            playAt(shuffle ? 0 : selected.index);
        }
        if (track) {
            showNowPlaying(library);
        }
    }

    function playAt(index) {
        if (index < 0 || !queue[index]) {
            return;
        }
        queueIndex = index;
        trackSerial++;
        scrobbled = false;
        playbackError = "";
        startingTrack = true;
        if (player) {
            startTrack();
        } else if (playback.status === Loader.Error) {
            missingPlayer();
        }
        if (section === "queue") {
            library.currentIndex = index;
        }
    }

    function startTrack() {
        player.stop();
        const source = Music.mediaUrl(bridge, generation, "stream", track.id);
        if (playbackError || player.source.toString() === source) {
            player.source = "";
        }
        player.source = source;
        player.play();
    }

    function missingPlayer() {
        startingTrack = false;
        playbackError = i18n("Qt Multimedia could not load. Install Fedora’s qt6-qtmultimedia package and restart Fedora TV.");
    }

    function playbackFailed(unsupportedFormat) {
        if (!track) {
            return;
        }
        startingTrack = false;
        const serial = trackSerial;
        playbackError = unsupportedFormat ? i18n("This audio format could not be played. Check the installed audio codecs.")
            : i18n("Playback failed. Retry or skip to another track.");
        if (bridge) {
            send({ action: "checkStream", parameters: { id: track.id } }, (message) => {
                if (serial === trackSerial && message && !player?.playing) {
                    playbackError = message;
                }
            });
        }
    }

    function step(direction, finished) {
        const index = Music.nextIndex(queueIndex, queue.length, direction, repeatMode, finished);
        if (index >= 0) {
            playAt(index);
        }
    }

    function toggle() {
        if (player && track) {
            if (playbackError) {
                playAt(queueIndex);
            } else if (player.playing) {
                player.pause();
            } else {
                player.play();
            }
        }
    }

    function setShuffle(value) {
        if (shuffle === value) {
            return;
        }
        const selected = track;
        shuffle = value;
        queue = shuffle ? Music.shuffleQueue(orderedQueue, orderedQueue.indexOf(selected), Math.random) : orderedQueue;
        queueIndex = queue.indexOf(selected);
        if (section === "queue") {
            items = queue;
        }
    }

    function reportPosition() {
        if (seeking) {
            seeking = false;
            raisedSeek = true;
        }
        if (!track || !player || scrobbled || !track.duration || player.position < Math.min(240000, track.duration * 500)
                || player.position < 1000) {
            return;
        }
        scrobbled = true;
        send({ action: "scrobble", parameters: { id: track.id, submission: "true" } }, () => {});
    }

    function seekTo(value) {
        if (player?.seekable) {
            seeking = true;
            player.position = Math.max(0, Math.min(player.duration, value));
        }
    }

    function mediaCommand(command) {
        if (!player || !track) {
            return;
        }
        const [action, value, position] = command;
        switch (action) {
        case "PlayPause": toggle(); break;
        case "Play": if (!player.playing) toggle(); break;
        case "Pause": player.pause(); break;
        case "Stop": player.stop(); break;
        case "Next": step(1, false); break;
        case "Previous": step(-1, false); break;
        case "Seek": seekTo(player.position + value / 1000); break;
        case "SetPosition":
            if (value === "/org/mpris/MediaPlayer2/track/" + trackSerial) seekTo(position / 1000);
            break;
        case "Volume": player.volume = Math.max(0, Math.min(1, value)); break;
        case "Shuffle": setShuffle(value); break;
        case "LoopStatus": if (["None", "Track", "Playlist"].includes(value)) repeatMode = value; break;
        }
    }

    function exchangeMediaState() {
        if (exchanging) {
            return;
        }
        const state = {
            PlaybackStatus: player?.playing ? "Playing" : player?.paused ? "Paused" : "Stopped",
            Position: (player?.position || 0) * 1000, Volume: player?.volume ?? 1,
            Shuffle: shuffle, LoopStatus: repeatMode, CanPlay: !!player && !!track,
            CanPause: !!player && !!track, CanSeek: player?.seekable || false,
            CanGoNext: Music.nextIndex(queueIndex, queue.length, 1, repeatMode, false) >= 0,
            CanGoPrevious: Music.nextIndex(queueIndex, queue.length, -1, repeatMode, false) >= 0,
            track: track ? { serial: trackSerial, title: track.name, artist: track.artist,
                album: track.album, length: (player?.duration || track.duration * 1000) * 1000 } : null,
            seeked: raisedSeek
        };
        raisedSeek = false;
        exchanging = true;
        send({ action: "media", state }, (error, result) => {
            exchanging = false;
            if (!error && connected) {
                (result.commands || []).forEach(mediaCommand);
            }
        });
    }

    Loader {
        id: playback
        active: page.connected
        source: "GtvMusicPlayback.qml"
        onLoaded: if (page.startingTrack && page.track) page.startTrack()
        onStatusChanged: if (status === Loader.Error && page.track) page.missingPlayer()
    }
    Connections {
        target: page.player
        function onEnded() { page.step(1, true); }
        function onUnavailable(error) { page.playbackFailed(error); }
        function onPlayingChanged() {
            if (page.player.playing) {
                page.startingTrack = false;
                page.playbackError = "";
            }
        }
        function onPositionChanged() { page.reportPosition(); }
    }

    Timer {
        interval: 20000
        running: page.startingTrack
        onTriggered: page.playbackFailed(false)
    }

    Timer {
        interval: 500
        running: page.connected && page.mpris && page.track !== null
        repeat: true
        triggeredOnStart: true
        onTriggered: page.exchangeMediaState()
    }

    Timer {
        interval: 30000
        running: page.bridge !== ""
        repeat: true
        onTriggered: page.send({ action: "heartbeat" }, (error) => {
            if (error && !page.configuring) {
                page.generation = "";
                page.requestId++;
                page.loading = false;
                page.items = [];
                page.resetPlayback();
                page.bridge = "";
                page.notice = error;
            }
        })
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Back && page.selections.length) {
            page.selections = page.selections.slice(0, -1);
            page.load(true);
            library.forceActiveFocus();
            event.accepted = true;
        }
    }

    Column {
        id: contents
        x: 0
        y: page.contentTop
        width: page.width
        spacing: 16 * page.u

        Row {
            x: page.sideMargin
            spacing: 12 * page.u
            GtvTab {
                id: settingsTab
                text: page.connected ? i18n("Music server") : i18n("Connect music server")
                KeyNavigation.right: nowTab
                Keys.onUpPressed: page.navigateUp()
                Keys.onDownPressed: if (sections.visible) sections.forceActiveFocus()
                onActivated: {
                    if (!page.bridge) {
                        page.focusFirst();
                    }
                    settings.open();
                }
            }
            GtvTab {
                id: nowTab
                text: i18n("Now playing")
                visible: page.track !== null
                KeyNavigation.left: settingsTab
                KeyNavigation.right: queueTab
                Keys.onUpPressed: page.navigateUp()
                Keys.onDownPressed: sections.forceActiveFocus()
                onActivated: page.showNowPlaying(nowTab)
            }
            GtvTab {
                id: queueTab
                text: i18n("Queue")
                visible: nowTab.visible
                KeyNavigation.left: nowTab
                KeyNavigation.right: miniPlay
                Keys.onUpPressed: page.navigateUp()
                Keys.onDownPressed: sections.forceActiveFocus()
                onActivated: page.switchSection("queue")
            }
            GtvTab {
                id: miniPlay
                visible: nowTab.visible
                enabled: !!page.player && !page.startingTrack
                iconName: page.player?.playing ? "media-playback-pause" : "media-playback-start"
                Accessible.name: page.player?.playing ? i18n("Pause") : i18n("Play")
                KeyNavigation.left: queueTab
                Keys.onUpPressed: page.navigateUp()
                Keys.onDownPressed: sections.forceActiveFocus()
                onActivated: page.toggle()
            }
            QQC2.Label {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, page.width - 2 * page.sideMargin - settingsTab.width - nowTab.width
                    - queueTab.width - miniPlay.width - 52 * page.u)
                visible: nowTab.visible && width > 100 * page.u
                elide: Text.ElideRight
                textFormat: Text.PlainText
                color: "#bdc1c6"
                text: page.playbackError || (page.startingTrack ? i18n("Starting playback…") : page.track?.name || "")
            }
        }

        ListView {
            id: sections
            visible: page.connected
            x: page.sideMargin
            width: page.width - 2 * page.sideMargin
            height: 64 * page.u
            orientation: ListView.Horizontal
            spacing: 10 * page.u
            clip: true
            keyNavigationEnabled: true
            model: [
                { key: "recent", title: i18n("Recently played") }, { key: "newest", title: i18n("Recently added") },
                { key: "frequent", title: i18n("Frequently played") }, { key: "favorites", title: i18n("Favorites") },
                { key: "albums", title: i18n("Albums") }, { key: "artists", title: i18n("Artists") },
                { key: "songs", title: i18n("Songs") }, { key: "playlists", title: i18n("Playlists") },
                { key: "search", title: i18n("Search") }
            ]
            Keys.onUpPressed: settingsTab.forceActiveFocus()
            Keys.onDownPressed: {
                if (search.visible) {
                    search.forceActiveFocus();
                } else if (up.visible) {
                    up.forceActiveFocus();
                } else if (library.visible) {
                    library.forceActiveFocus();
                } else if (retry.visible) {
                    retry.forceActiveFocus();
                }
            }
            focus: true
            delegate: GtvTab {
                required property var modelData
                required property int index
                focus: true
                y: 6 * page.u
                text: modelData.title
                selected: page.section === modelData.key
                onActivated: {
                    sections.currentIndex = index;
                    page.switchSection(modelData.key);
                }
            }
        }

        GtvSearchField {
            id: search
            visible: page.connected && page.section === "search" && !up.visible
            x: page.sideMargin
            width: Math.min(500 * page.u, page.width / 2)
            placeholderText: i18n("Search music")
            onTextChanged: if (visible) queryTimer.restart()
            onNavigateUp: sections.forceActiveFocus()
            onNavigateDown: {
                if (library.visible) {
                    library.forceActiveFocus();
                } else if (retry.visible) {
                    retry.forceActiveFocus();
                }
            }
        }
        Timer {
            id: queryTimer
            interval: 300
            onTriggered: if (search.visible) page.load(true)
        }

        GtvTab {
            id: up
            x: page.sideMargin
            visible: page.selections.length > 0
            iconName: "go-previous"
            text: visible ? page.selections[page.selections.length - 1].name : ""
            KeyNavigation.up: sections
            Keys.onDownPressed: {
                if (library.visible) {
                    library.forceActiveFocus();
                } else if (retry.visible) {
                    retry.forceActiveFocus();
                }
            }
            onActivated: {
                page.selections = page.selections.slice(0, -1);
                page.load(true);
                if (!visible) {
                    sections.forceActiveFocus();
                }
            }
        }

        GtvRow {
            id: library
            objectName: "musicLibrary"
            width: page.width
            height: implicitHeight
            title: page.section === "queue" ? i18n("Playback queue") : ""
            sideMargin: page.sideMargin
            cardWidth: 230 * page.u
            cardHeight: 138 * page.u
            model: page.items
            onNavigateUp: {
                if (up.visible) {
                    up.forceActiveFocus();
                } else if (search.visible) {
                    search.forceActiveFocus();
                } else {
                    sections.forceActiveFocus();
                }
            }
            onNavigateDown: if (retry.visible) retry.forceActiveFocus()
            delegate: GtvCard {
                required property int index
                required property var modelData
                cardWidth: library.cardWidth
                cardHeight: library.cardHeight
                text: modelData.name
                subtitle: [modelData.artist, modelData.album].filter(value => value).join(" · ")
                iconSource: modelData.kind === "artist" ? "system-users" : "audio-x-generic"
                artworkSource: page.art(modelData.art)
                onPointerSelected: library.currentIndex = index
                onActivated: page.choose(modelData, index)
            }
        }

        GtvTab {
            id: retry
            x: page.sideMargin
            visible: page.connected && !page.loading && (page.more || page.notice !== "")
            text: page.notice ? i18n("Retry") : i18n("Load more")
            Keys.onUpPressed: {
                if (library.visible) {
                    library.forceActiveFocus();
                } else {
                    sections.forceActiveFocus();
                }
            }
            onActivated: page.load(!page.more)
        }

        QQC2.Label {
            x: page.sideMargin
            width: page.width - 2 * x
            wrapMode: Text.WordWrap
            color: "#bdc1c6"
            text: page.loading ? i18n("Loading music…") : page.notice
                || (!page.connected ? i18n("Connect an optional Subsonic or Navidrome server.")
                    : !library.visible && !page.more ? (page.selections[page.selections.length - 1]?.kind === "playlist"
                        ? i18n("This playlist has no available tracks.")
                        : page.section !== "search" || search.text.trim() ? i18n("No music found.") : "") : "")
        }
    }

    QQC2.Popup {
        id: settings
        property string message: ""
        parent: page.popupHost
        anchors.centerIn: parent
        width: Math.min(parent.width - 40, 660 * page.u)
        modal: true
        focus: true
        closePolicy: QQC2.Popup.CloseOnEscape
        onOpened: server.forceActiveFocus()
        onClosed: {
            password.clear();
            if (page.visible) {
                settingsTab.forceActiveFocus();
            }
        }
        Bigscreen.BackHandler.enabled: settings.opened
            && !server.keyboardOpen && !username.keyboardOpen && !password.keyboardOpen
        Bigscreen.BackHandler.onActivated: settings.close()

        contentItem: Column {
            spacing: 10 * page.u
            GtvSearchField {
                id: server
                width: parent.width
                extendedKeyboard: true
                placeholderText: i18n("Music server URL")
                onNavigateDown: username.forceActiveFocus()
            }
            QQC2.Label {
                width: parent.width
                visible: server.text.trim().toLowerCase().startsWith("http://")
                wrapMode: Text.WordWrap
                text: i18n("Local HTTP traffic is unencrypted. Use it only on a trusted network.")
            }
            GtvSearchField {
                id: username
                width: parent.width
                extendedKeyboard: true
                placeholderText: i18n("Username")
                onNavigateUp: server.forceActiveFocus()
                onNavigateDown: password.forceActiveFocus()
            }
            GtvSearchField {
                id: password
                width: parent.width
                extendedKeyboard: true
                placeholderText: i18n("Password")
                echoMode: TextInput.Password
                inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText
                onNavigateUp: username.forceActiveFocus()
                onNavigateDown: testTab.forceActiveFocus()
            }
            GtvTab {
                id: testTab
                text: i18n("Test connection")
                KeyNavigation.up: password
                KeyNavigation.down: saveTab
                onActivated: page.configure("test")
            }
            GtvTab {
                id: saveTab
                text: i18n("Save")
                KeyNavigation.up: testTab
                KeyNavigation.down: disconnectTab
                onActivated: page.configure("save")
            }
            GtvTab {
                id: disconnectTab
                text: i18n("Disconnect / Reset")
                KeyNavigation.up: saveTab
                onActivated: page.disconnect()
            }
            QQC2.Label {
                width: parent.width
                wrapMode: Text.WordWrap
                text: page.configuring && !settings.message ? i18n("Starting music service…") : settings.message
            }
        }
    }

    QQC2.Popup {
        id: nowPlaying
        objectName: "musicNowPlaying"
        parent: page.popupHost
        anchors.centerIn: parent
        width: parent.width
        height: parent.height
        modal: true
        focus: true
        background: Rectangle { color: "#0B0D12" }
        Bigscreen.BackHandler.enabled: nowPlaying.opened
        Bigscreen.BackHandler.onActivated: nowPlaying.close()
        onOpened: (playButton.enabled ? playButton : backButton).forceActiveFocus()
        onClosed: {
            if (page.visible && page.returnFromPlayer?.visible) {
                page.returnFromPlayer.forceActiveFocus();
            } else if (page.visible) {
                settingsTab.forceActiveFocus();
            }
        }

        contentItem: Column {
            spacing: 16 * page.u
            Keys.onBackPressed: nowPlaying.close()
            Keys.onEscapePressed: nowPlaying.close()
            Item {
                anchors.horizontalCenter: parent.horizontalCenter
                width: height
                height: Math.min(360 * page.u, nowPlaying.height * 0.34)
                Kirigami.Icon {
                    anchors.fill: parent
                    visible: cover.status !== Image.Ready
                    source: "audio-x-generic"
                }
                Image {
                    id: cover
                    anchors.fill: parent
                    fillMode: Image.PreserveAspectFit
                    source: page.art(page.track?.art)
                    asynchronous: true
                }
            }
            QQC2.Label {
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width * 0.85
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: page.track?.name || ""
                font.pixelSize: 32 * page.u
                color: "white"
            }
            QQC2.Label {
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width * 0.85
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: [page.track?.artist, page.track?.album].filter(value => value).join(" · ")
                font.pixelSize: 22 * page.u
                color: "#bdc1c6"
            }
            QQC2.Label {
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width * 0.85
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                visible: text.length > 0
                text: page.playbackError || (page.startingTrack ? i18n("Starting playback…") : "")
                color: "#bdc1c6"
            }
            QQC2.Slider {
                id: seek
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width * 0.65
                to: Math.max(1, page.trackDuration)
                stepSize: 5000
                enabled: page.player?.seekable || false
                Binding on value { when: !seek.pressed; value: page.player?.position || 0 }
                onMoved: page.seekTo(value)
                KeyNavigation.down: playButton
            }
            QQC2.Label {
                anchors.horizontalCenter: parent.horizontalCenter
                function time(ms) {
                    const seconds = Math.floor((ms || 0) / 1000);
                    return Math.floor(seconds / 60) + ":" + String(seconds % 60).padStart(2, "0");
                }
                text: time(page.player?.position) + " / " + time(page.trackDuration)
                color: "#bdc1c6"
            }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 12 * page.u
                GtvTab {
                    id: backButton
                    objectName: "musicBack"
                    text: i18n("Back")
                    KeyNavigation.right: prev
                    onActivated: nowPlaying.close()
                }
                GtvTab {
                    id: prev
                    objectName: "musicPrevious"
                    iconName: "media-skip-backward"
                    Accessible.name: i18n("Previous track")
                    KeyNavigation.left: backButton
                    KeyNavigation.right: playButton
                    KeyNavigation.up: seek
                    KeyNavigation.down: volume
                    onActivated: page.step(-1, false)
                }
                GtvTab {
                    id: playButton
                    objectName: "musicPlayPause"
                    text: page.player?.playing ? i18n("Pause") : page.playbackError && page.player ? i18n("Retry") : i18n("Play")
                    enabled: page.player !== null
                    KeyNavigation.left: prev
                    KeyNavigation.right: next
                    KeyNavigation.up: seek
                    KeyNavigation.down: volume
                    onActivated: page.toggle()
                }
                GtvTab {
                    id: next
                    objectName: "musicNext"
                    iconName: "media-skip-forward"
                    Accessible.name: i18n("Next track")
                    KeyNavigation.left: playButton
                    KeyNavigation.right: shuffleButton
                    KeyNavigation.up: seek
                    KeyNavigation.down: volume
                    onActivated: page.step(1, false)
                }
                GtvTab {
                    id: shuffleButton
                    text: i18n("Shuffle")
                    selected: page.shuffle
                    KeyNavigation.left: next
                    KeyNavigation.right: repeatButton
                    KeyNavigation.up: seek
                    KeyNavigation.down: volume
                    onActivated: page.setShuffle(!page.shuffle)
                }
                GtvTab {
                    id: repeatButton
                    text: page.repeatMode === "Track" ? i18n("Repeat song")
                        : page.repeatMode === "Playlist" ? i18n("Repeat queue") : i18n("Repeat off")
                    KeyNavigation.left: shuffleButton
                    KeyNavigation.up: seek
                    KeyNavigation.down: volume
                    onActivated: page.repeatMode = page.repeatMode === "None" ? "Playlist"
                        : page.repeatMode === "Playlist" ? "Track" : "None"
                }
            }
            QQC2.Slider {
                id: volume
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width * 0.4
                stepSize: 0.05
                Accessible.name: i18n("Music volume")
                Binding on value { when: !volume.pressed; value: page.player?.volume ?? 1 }
                onMoved: if (page.player) page.player.volume = value
                KeyNavigation.up: playButton
            }
        }
    }
}
