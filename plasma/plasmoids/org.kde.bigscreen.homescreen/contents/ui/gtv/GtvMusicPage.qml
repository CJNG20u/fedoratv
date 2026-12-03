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
    property string section: "overview"
    property var selections: []
    property var items: []
    property int offset: 0
    property bool songsByAlbum: false
    property bool more: false
    property bool appendingPage: false
    property var libraryRequest: (request, done) => page.send(request, done)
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
    property Item returnFromMini: null
    property var libraryHistory: []
    property var shelves: ({})
    property int overviewRequest: 0
    property bool overviewLoading: false
    property string overviewError: ""
    readonly property var featured: Music.featuredAlbum(shelves)
    readonly property var categories: [
        { key: "recent", title: i18n("Recently played") }, { key: "newest", title: i18n("Recently added") },
        { key: "frequent", title: i18n("Frequently played") }, { key: "favorites", title: i18n("Favorites") },
        { key: "albums", title: i18n("Albums") }, { key: "artists", title: i18n("Artists") },
        { key: "songs", title: i18n("Songs") }, { key: "playlists", title: i18n("Playlists") }
    ]
    readonly property var track: queue[queueIndex] || null
    readonly property var player: playback.item
    readonly property real trackDuration: player?.duration || (track?.duration || 0) * 1000

    function focusFirst() {
        (connected ? sections : settingsTab).forceActiveFocus();
        ensureConnection();
        return true;
    }

    onVisibleChanged: if (visible) ensureConnection()

    function ensureConnection() {
        if (connected || configuring) {
            return;
        }
        if (bridge) {
            restoreConnection();
        } else {
            configuring = true;
            startBridge();
        }
    }

    function bridgeStarted(address) {
        configuring = false;
        if (!/^http:\/\/127\.0\.0\.1:[0-9]+\/[A-Za-z0-9_-]+$/.test(address)) {
            notice = i18n("Music service could not start.");
            return;
        }
        bridge = address;
        restoreConnection();
    }

    function restoreConnection() {
        configuring = true;
        send({ action: "restore" }, (error, result) => {
            configuring = false;
            notice = error;
            if (result.settings) {
                if (!settings.opened || !server.text) {
                    server.text = result.settings.url || "";
                }
                if (!settings.opened || !username.text) {
                    username.text = result.settings.username || "";
                }
            }
            if (error) {
                settings.message = error;
            }
            if (result.generation) {
                generation = result.generation;
                mpris = result.mpris;
                resetLibrary();
                loadOverview();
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
                : result.storage === "keyring" ? i18n("Connection saved with the password in Secret Service.")
                    : i18n("Connection saved in your private Music settings."));
            if (!error && action === "save") {
                resetPlayback();
                generation = result.generation;
                mpris = result.mpris;
                notice = settings.message;
                resetLibrary();
                loadOverview();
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
        send({ action: "disconnect" }, (error, result) => {
            configuring = false;
            if (!error) {
                generation = "";
                resetLibrary();
                resetPlayback();
                server.clear();
                username.clear();
                password.clear();
            }
            settings.message = error || (result.cleared ? i18n("Server forgotten.")
                : i18n("Server forgotten. Unlock Secret Service to remove any remaining keyring copy."));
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
            library.currentIndex = 0;
            library.positionViewAtBeginning();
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
        libraryRequest(request, (error, result) => {
            if (id !== requestId) {
                return;
            }
            loading = false;
            notice = error;
            if (!error) {
                var data = Music.unpack(request, result);
                var previousCount = items.length;
                appendingPage = !reset;
                items = reset ? data.items : Music.appendPage(items, data.items);
                appendingPage = false;
                more = data.paginated && (items.length > previousCount || (data.byAlbum && !data.items.length));
                offset = data.nextOffset ?? offset + Music.pageSize;
                songsByAlbum = data.byAlbum === true;
            }
        });
    }

    function resetLibrary() {
        overviewRequest++;
        requestId++;
        overviewLoading = false;
        loading = false;
        shelves = {};
        overviewError = "";
        libraryHistory = [];
        selections = [];
        items = [];
        section = "overview";
        overview.contentY = 0;
    }

    function loadOverview() {
        if (!connected || overviewLoading) {
            return;
        }
        const token = ++overviewRequest;
        overviewLoading = true;
        overviewError = "";
        loadShelf(token, 0);
    }

    function loadShelf(token, index) {
        if (token !== overviewRequest) {
            return;
        }
        if (index === categories.length) {
            overviewLoading = false;
            return;
        }
        const sectionKey = categories[index].key;
        const request = Music.request(sectionKey, 0, "");
        libraryRequest(request, (error, result) => {
            if (token !== overviewRequest) {
                return;
            }
            if (error) {
                overviewError = error;
            } else {
                var updated = Object.assign({}, shelves);
                updated[sectionKey] = Music.unpack(request, result);
                shelves = updated;
            }
            loadShelf(token, index + 1);
        });
    }

    function snapshot(origin) {
        return { section, selections, items, offset, songsByAlbum, more, notice,
            index: library.currentIndex, origin };
    }

    function backInLibrary() {
        if (!libraryHistory.length) {
            switchSection("overview");
            sections.forceActiveFocus();
            return;
        }
        const previous = libraryHistory[libraryHistory.length - 1];
        libraryHistory = libraryHistory.slice(0, -1);
        requestId++;
        loading = false;
        section = previous.section;
        selections = previous.selections;
        items = previous.items;
        offset = previous.offset;
        songsByAlbum = previous.songsByAlbum;
        more = previous.more;
        notice = previous.notice;
        if (previous.origin?.visible) {
            previous.origin.forceActiveFocus();
        } else {
            focusLibrary();
        }
        if (section !== "overview") {
            library.currentIndex = previous.index;
            library.positionViewAtIndex(previous.index, GridView.Contain);
        }
    }

    function switchSection(value, origin) {
        libraryHistory = origin ? [snapshot(origin)] : [];
        section = value;
        selections = [];
        if (value === "overview") {
            requestId++;
            loading = false;
            notice = "";
            if (!Object.keys(shelves).length) {
                loadOverview();
            }
        } else if (shelves[value]?.items.length) {
            requestId++;
            loading = false;
            notice = "";
            const data = shelves[value];
            items = data.items;
            offset = data.nextOffset ?? Music.pageSize;
            more = data.paginated;
            songsByAlbum = data.byAlbum === true;
            library.currentIndex = 0;
            library.positionViewAtBeginning();
        } else {
            load(true);
        }
        if (origin || section === "search") {
            focusLibrary();
        }
    }

    function art(id, size = 480) {
        return Music.mediaUrl(bridge, generation, "art", id, size);
    }

    function showNowPlaying(returnTo) {
        returnFromPlayer = returnTo;
        nowPlaying.open();
    }

    function choose(item, rowIndex, origin = library, sourceItems = items) {
        if (item.kind !== "song") {
            libraryHistory = libraryHistory.concat([snapshot(origin)]);
            if (section === "overview") {
                section = item.kind;
            }
            selections = selections.concat([item]);
            load(true);
            backTab.forceActiveFocus();
            return;
        }
        if (section === "queue") {
            playAt(rowIndex);
        } else {
            const selected = Music.songQueue(sourceItems, rowIndex);
            if (selected.index < 0) {
                playbackError = i18n("The selected track is no longer in the list.");
                return;
            }
            orderedQueue = selected.songs;
            queue = shuffle ? Music.shuffleQueue(orderedQueue, selected.index, Math.random) : orderedQueue;
            playAt(shuffle ? 0 : selected.index);
        }
        if (track) {
            showNowPlaying(origin);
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
                page.resetLibrary();
                page.resetPlayback();
                page.bridge = "";
                page.notice = error;
            }
        })
    }

    function categoryTitle(key) {
        return categories.find(category => category.key === key)?.title
            || (key === "search" ? i18n("Search") : key === "queue" ? i18n("Queue") : i18n("Library"));
    }

    function focusMini(origin) {
        if (mini.visible) {
            returnFromMini = origin;
            miniTrack.forceActiveFocus();
        }
    }

    function focusFromMini() {
        if (returnFromMini?.visible) {
            returnFromMini.forceActiveFocus();
        } else {
            focusLibrary();
        }
    }

    function focusLibrary() {
        if (section === "overview") {
            moveShelf(-2, 1);
        } else if (search.visible) {
            search.forceActiveFocus();
        } else if (backTab.visible) {
            backTab.forceActiveFocus();
        } else if (library.count) {
            library.forceActiveFocus();
        } else if (detailAction.visible) {
            detailAction.forceActiveFocus();
        } else {
            sections.forceActiveFocus();
        }
    }

    function moveShelf(index, direction) {
        for (let next = index + direction; next >= -1 && next < shelfRepeater.count; next += direction) {
            const target = next === -1 ? feature : shelfRepeater.itemAt(next);
            if (target?.visible) {
                target.forceActiveFocus();
                return;
            }
        }
        if (direction < 0 || index === -2) {
            (overviewRetry.visible ? overviewRetry : sections).forceActiveFocus();
        } else if (overviewRetry.visible) {
            overviewRetry.forceActiveFocus();
            revealShelf(overviewRetry);
        } else {
            focusMini(index === -1 ? feature : shelfRepeater.itemAt(index));
        }
    }

    function revealShelf(item) {
        const top = item.y - 5 * u;
        const bottom = item.y + item.height + 5 * u;
        if (top < overview.contentY) {
            overview.contentY = Math.max(0, top);
        } else if (bottom > overview.contentY + overview.height) {
            overview.contentY = Math.min(Math.max(0, overview.contentHeight - overview.height), bottom - overview.height);
        }
    }

    function moreOnApproach() {
        if (more && !loading && !notice && library.count && library.currentIndex > 0
                && library.currentIndex >= library.count - library.columns) {
            load(false);
        }
    }

    Bigscreen.BackHandler.enabled: visible && !dialogOpen && section !== "overview"
    Bigscreen.BackHandler.onActivated: page.backInLibrary()
    Keys.onPressed: event => {
        if ((event.key === Qt.Key_Back || event.key === Qt.Key_Escape) && page.section !== "overview") {
            page.backInLibrary();
            event.accepted = true;
        }
    }

    Rectangle {
        y: page.contentTop
        width: page.width
        height: Math.max(0, page.height - y)
        gradient: Gradient {
            GradientStop { position: 0; color: "#151e2f" }
            GradientStop { position: 1; color: "#0d1320" }
        }
    }

    Row {
        id: toolbar
        x: page.sideMargin
        y: page.contentTop + 6 * page.u
        width: page.width - 2 * x
        height: 56 * page.u
        spacing: 12 * page.u

        GtvTab {
            id: settingsTab
            anchors.verticalCenter: parent.verticalCenter
            text: page.connected ? i18n("Music server") : i18n("Connect music server")
            KeyNavigation.right: sections
            Keys.onUpPressed: page.navigateUp()
            Keys.onDownPressed: if (page.connected) page.focusLibrary()
            onActivated: {
                if (!page.bridge) {
                    page.focusFirst();
                }
                settings.open();
            }
        }

        ListView {
            id: sections
            objectName: "musicCategories"
            visible: page.connected
            width: toolbar.width - settingsTab.width - toolbar.spacing
            height: toolbar.height
            orientation: ListView.Horizontal
            spacing: 9 * page.u
            clip: true
            keyNavigationEnabled: true
            boundsBehavior: Flickable.StopAtBounds
            model: [{ key: "overview", title: i18n("Library") }].concat(page.categories,
                [{ key: "search", title: i18n("Search") }])
            Keys.onUpPressed: page.navigateUp()
            Keys.onDownPressed: page.focusLibrary()
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Left && currentIndex === 0) {
                    settingsTab.forceActiveFocus();
                    event.accepted = true;
                } else {
                    event.accepted = false;
                }
            }
            delegate: GtvTab {
                required property var modelData
                required property int index
                focus: true
                y: (sections.height - height) / 2
                text: modelData.title
                selected: page.section === modelData.key && page.selections.length === 0
                onActivated: {
                    sections.currentIndex = index;
                    page.switchSection(modelData.key);
                }
            }
        }
    }

    Flickable {
        id: overview
        objectName: "musicOverview"
        visible: page.connected && page.section === "overview"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: toolbar.bottom
        anchors.topMargin: 12 * page.u
        anchors.bottom: mini.top
        anchors.bottomMargin: 10 * page.u
        contentHeight: shelvesColumn.height + 12 * page.u
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        Column {
            id: shelvesColumn
            width: overview.width
            spacing: 16 * page.u

            GtvAppTile {
                id: feature
                objectName: "musicFeatured"
                visible: !!page.featured
                x: page.sideMargin
                width: parent.width - 2 * x
                height: 216 * page.u
                activeFocusOnTab: true
                Accessible.role: Accessible.Button
                Accessible.name: page.featured?.item.name || ""
                onActivated: if (page.featured) page.choose(page.featured.item, 0, feature)
                onActiveFocusChanged: if (activeFocus) page.revealShelf(feature)
                Keys.onUpPressed: sections.forceActiveFocus()
                Keys.onDownPressed: page.moveShelf(-1, 1)

                Rectangle {
                    anchors.fill: parent
                    radius: 16 * page.u
                    color: "#23344d"
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0; color: "#202d4a" }
                        GradientStop { position: 1; color: "#364e69" }
                    }
                }
                Image {
                    id: featureArt
                    anchors.right: parent.right
                    anchors.rightMargin: 30 * page.u
                    anchors.verticalCenter: parent.verticalCenter
                    width: 192 * page.u
                    height: width
                    source: overview.visible && overview.contentY < feature.height
                        ? page.art(page.featured?.item.art, 384) : ""
                    sourceSize: Qt.size(384, 384)
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                }
                Kirigami.Icon {
                    anchors.centerIn: featureArt
                    width: 60 * page.u
                    height: width
                    visible: featureArt.status !== Image.Ready
                    source: "audio-x-generic"
                    isMask: true
                    color: "#b4c7e3"
                }
                Column {
                    anchors.left: parent.left
                    anchors.leftMargin: 32 * page.u
                    anchors.right: featureArt.left
                    anchors.rightMargin: 24 * page.u
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 7 * page.u
                    Text {
                        text: page.featured ? page.categoryTitle(page.featured.section) : ""
                        color: "#bad5fc"
                        font.pixelSize: 17 * page.u
                    }
                    Text {
                        width: parent.width
                        text: page.featured?.item.name || ""
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: "#f4f8ff"
                        font.pixelSize: 39 * page.u
                        font.weight: Font.DemiBold
                    }
                    Text {
                        width: parent.width
                        text: page.featured?.item.artist || ""
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: "#c5d5ed"
                        font.pixelSize: 21 * page.u
                    }
                    Text {
                        text: i18n("Open album  ›")
                        color: "#e8f3ff"
                        font.pixelSize: 17 * page.u
                    }
                }
                Rectangle {
                    anchors.fill: parent
                    radius: 16 * page.u
                    color: "transparent"
                    border.width: (feature.activeFocus ? 3 : 1) * page.u
                    border.color: feature.activeFocus ? "#e0eeff" : "#536984"
                }
            }

            Repeater {
                id: shelfRepeater
                model: page.categories
                GtvMusicShelf {
                    id: shelf
                    objectName: "musicShelf_" + modelData.key
                    required property int index
                    required property var modelData
                    readonly property var fullEntries: page.shelves[modelData.key]?.items || []
                    width: shelvesColumn.width
                    visible: fullEntries.length > 0
                    entries: fullEntries.slice(0, Music.previewSize)
                    title: modelData.title
                    sideMargin: page.sideMargin
                    unit: page.u
                    artworkFor: id => page.art(id, 384)
                    loadArtwork: overview.visible && y + height >= overview.contentY - 24 * page.u
                        && y <= overview.contentY + overview.height + 24 * page.u
                    onActiveFocusChanged: if (activeFocus) page.revealShelf(shelf)
                    onYChanged: if (activeFocus) Qt.callLater(page.revealShelf, shelf)
                    onMoveVertical: direction => page.moveShelf(index, direction)
                    onSeeAll: page.switchSection(modelData.key, shelf)
                    onSelected: (entry, rowIndex) => page.choose(entry, rowIndex, shelf, fullEntries)
                }
            }

            Text {
                x: page.sideMargin
                width: parent.width - 2 * x
                visible: page.overviewLoading || page.overviewError !== "" || !page.hasOverviewContent
                wrapMode: Text.Wrap
                text: page.overviewLoading ? i18n("Loading music…") : page.overviewError
                    || i18n("Your library is empty. Add music on your server to see it here.")
                color: "#becde4"
                font.pixelSize: 19 * page.u
            }
            GtvTab {
                id: overviewRetry
                x: page.sideMargin
                visible: !page.overviewLoading && page.overviewError !== ""
                text: i18n("Retry library")
                Keys.onUpPressed: page.moveShelf(shelfRepeater.count, -1)
                Keys.onDownPressed: page.focusMini(overviewRetry)
                onActivated: {
                    page.loadOverview();
                    sections.forceActiveFocus();
                }
            }
        }
    }

    readonly property bool hasOverviewContent: categories.some(category => (shelves[category.key]?.items.length || 0) > 0)

    Column {
        id: detailHeader
        visible: page.connected && page.section !== "overview"
        anchors.top: toolbar.bottom
        anchors.topMargin: 10 * page.u
        x: page.sideMargin
        width: page.width - 2 * x
        spacing: 6 * page.u

        GtvTab {
            id: backTab
            visible: page.section !== "overview"
            text: i18n("Back")
            iconName: "go-previous"
            Keys.onUpPressed: sections.forceActiveFocus()
            Keys.onDownPressed: search.visible ? search.forceActiveFocus()
                : library.count ? library.forceActiveFocus()
                : detailAction.visible ? detailAction.forceActiveFocus() : page.focusMini(backTab)
            onActivated: page.backInLibrary()
        }
        Text {
            width: parent.width
            text: page.selections[page.selections.length - 1]?.name || page.categoryTitle(page.section)
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.pixelSize: 29 * page.u
            font.weight: Font.DemiBold
            color: "#f1f5ff"
        }
        GtvSearchField {
            id: search
            visible: page.section === "search" && !page.selections.length
            width: Math.min(500 * page.u, parent.width)
            placeholderText: i18n("Search music")
            onTextChanged: if (visible) queryTimer.restart()
            onNavigateUp: backTab.forceActiveFocus()
            onNavigateDown: if (library.count) library.forceActiveFocus()
        }
    }

    Timer {
        id: queryTimer
        interval: 300
        onTriggered: if (search.visible) page.load(true)
    }

    ListModel { id: detailModel }
    onItemsChanged: {
        if (!appendingPage) {
            detailModel.clear();
        }
        for (let index = detailModel.count; index < items.length; ++index) {
            detailModel.append({ entry: items[index] });
        }
    }

    GridView {
        id: library
        objectName: "musicLibrary"
        visible: detailHeader.visible && count > 0
        anchors.top: detailHeader.bottom
        anchors.topMargin: 10 * page.u
        anchors.bottom: detailStatus.top
        x: page.sideMargin - 5 * page.u
        width: page.width - 2 * x
        clip: true
        cacheBuffer: 0
        boundsBehavior: Flickable.StopAtBounds
        keyNavigationEnabled: true
        readonly property bool compact: page.items.length > 0 && page.items.every(item => item.kind === "song")
        readonly property int columns: Math.max(1, Math.floor(width / ((compact ? 245 : 178) * page.u)))
        cellWidth: Math.floor(width / columns)
        cellHeight: (compact ? 92 : cellWidth / page.u + 54) * page.u
        model: detailModel
        onCurrentIndexChanged: if (activeFocus) page.moreOnApproach()
        onAtYEndChanged: {
            if (atYEnd && moving && contentY > originY + 1 && page.more && !page.loading && !page.notice) {
                page.load(false);
            }
        }
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Up && currentIndex < columns) {
                (search.visible ? search : backTab).forceActiveFocus();
                event.accepted = true;
            } else if (event.key === Qt.Key_Down && currentIndex + columns >= count) {
                if (detailAction.visible) {
                    detailAction.forceActiveFocus();
                } else if (page.more && !page.loading) {
                    page.load(false);
                } else {
                    page.focusMini(library);
                }
                event.accepted = true;
            } else {
                event.accepted = false;
            }
        }
        delegate: FocusScope {
            id: cell
            required property int index
            required property var entry
            width: library.cellWidth
            height: library.cellHeight
            GtvMusicCard {
                id: detailCard
                objectName: "musicDetailCard"
                x: 5 * page.u
                y: 5 * page.u
                width: parent.width - 10 * page.u
                height: entry.kind === "song" ? 79 * page.u : width + 52 * page.u
                unit: page.u
                entry: cell.entry
                artwork: library.visible ? page.art(entry.art, 384) : ""
                onPointerSelected: library.currentIndex = cell.index
                onActivated: page.choose(entry, cell.index)
                focus: true
            }
            focus: true
        }
    }

    Column {
        id: detailStatus
        visible: detailHeader.visible
        anchors.bottom: mini.top
        anchors.bottomMargin: visible ? 12 * page.u : 0
        x: page.sideMargin
        width: page.width - 2 * x
        spacing: 5 * page.u
        Text {
            width: parent.width
            visible: text !== ""
            wrapMode: Text.Wrap
            font.pixelSize: 18 * page.u
            color: "#c3d2ea"
            text: !detailHeader.visible ? "" : page.loading ? i18n("Loading music…") : page.notice
                || (library.count || page.more ? "" : search.visible && !search.text.trim()
                    ? i18n("Search by song, album, or artist.") : i18n("No music found in this collection."))
        }
        GtvTab {
            id: detailAction
            visible: detailHeader.visible && !page.loading && (!!page.notice || (page.more && !library.count))
            text: page.notice ? i18n("Retry") : i18n("Browse next albums")
            Keys.onUpPressed: (library.count ? library : backTab).forceActiveFocus()
            Keys.onDownPressed: page.focusMini(detailAction)
            onActivated: {
                page.load(!page.more);
                backTab.forceActiveFocus();
            }
        }
    }

    Text {
        visible: !page.connected
        x: page.sideMargin
        y: toolbar.y + toolbar.height + 22 * page.u
        width: page.width - 2 * x
        wrapMode: Text.Wrap
        text: page.configuring ? i18n("Connecting to your music library…")
            : page.notice || i18n("Connect your Subsonic or Navidrome server to browse your music.")
        font.pixelSize: 22 * page.u
        color: "#c5d3eb"
    }

    Rectangle {
        id: mini
        objectName: "musicMiniPlayer"
        visible: !!page.track
        x: page.sideMargin
        width: page.width - 2 * x
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 12 * page.u
        height: visible ? 78 * page.u : 0
        radius: 13 * page.u
        color: "#202c41"
        border.color: "#586b8a"

        Rectangle {
            x: 12 * page.u
            y: 2 * page.u
            width: Math.max(0, Math.min(1, (page.player?.position || 0) / Math.max(1, page.trackDuration))) * (mini.width - 2 * x)
            height: 2 * page.u
            color: "#a2c6ff"
        }
        GtvAppTile {
            id: miniTrack
            objectName: "musicMiniTrack"
            anchors.left: parent.left
            anchors.leftMargin: 8 * page.u
            anchors.right: transport.left
            anchors.rightMargin: 10 * page.u
            anchors.verticalCenter: parent.verticalCenter
            height: 65 * page.u
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: i18n("Now playing")
            KeyNavigation.right: miniPrevious
            Keys.onUpPressed: page.focusFromMini()
            onActivated: page.showNowPlaying(miniTrack)
            Rectangle {
                anchors.fill: parent
                radius: 9 * page.u
                color: miniTrack.activeFocus ? "#3d5374" : "transparent"
                border.width: miniTrack.activeFocus ? 2 * page.u : 0
                border.color: "#e4f0ff"
            }
            Image {
                id: miniArt
                x: 7 * page.u
                anchors.verticalCenter: parent.verticalCenter
                width: 52 * page.u
                height: width
                source: mini.visible ? page.art(page.track?.art, 384) : ""
                sourceSize: Qt.size(384, 384)
                asynchronous: true
                fillMode: Image.PreserveAspectCrop
            }
            Kirigami.Icon {
                anchors.centerIn: miniArt
                width: 28 * page.u
                height: width
                source: "audio-x-generic"
                visible: miniArt.status !== Image.Ready
            }
            Column {
                x: miniArt.x + miniArt.width + 12 * page.u
                width: parent.width - x - 8 * page.u
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4 * page.u
                Text {
                    width: parent.width
                    text: page.track?.name || ""
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.pixelSize: 19 * page.u
                    font.weight: Font.DemiBold
                    color: "#f3f6ff"
                }
                Text {
                    width: parent.width
                    text: page.playbackError || [page.player?.playing ? i18n("Playing") :
                        page.startingTrack ? i18n("Starting playback…") :
                        page.player?.paused ? i18n("Paused") : i18n("Stopped"), page.track?.artist].filter(Boolean).join(" · ")
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.pixelSize: 15 * page.u
                    color: "#c0d1ee"
                }
            }
        }
        Row {
            id: transport
            anchors.right: parent.right
            anchors.rightMargin: 13 * page.u
            anchors.verticalCenter: parent.verticalCenter
            spacing: 7 * page.u
            GtvTab {
                id: miniPrevious
                iconName: "media-skip-backward"
                text: i18n("Previous")
                Accessible.name: i18n("Previous track")
                KeyNavigation.left: miniTrack
                KeyNavigation.right: miniPlay
                Keys.onUpPressed: page.focusFromMini()
                onActivated: page.step(-1, false)
            }
            GtvTab {
                id: miniPlay
                objectName: "musicMiniPlay"
                text: page.player?.playing ? i18n("Pause") : i18n("Play")
                enabled: !!page.player
                KeyNavigation.left: miniPrevious
                KeyNavigation.right: miniNext
                Keys.onUpPressed: page.focusFromMini()
                onActivated: page.toggle()
            }
            GtvTab {
                id: miniNext
                objectName: "musicMiniNext"
                iconName: "media-skip-forward"
                text: i18n("Next")
                Accessible.name: i18n("Next track")
                KeyNavigation.left: miniPlay
                KeyNavigation.right: queueTab
                Keys.onUpPressed: page.focusFromMini()
                onActivated: page.step(1, false)
            }
            GtvTab {
                id: queueTab
                text: i18n("Queue")
                KeyNavigation.left: miniNext
                Keys.onUpPressed: page.focusFromMini()
                onActivated: page.switchSection("queue", queueTab)
            }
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
                placeholderText: i18n("Subsonic app password")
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
                text: i18n("Disconnect / Forget server")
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

    GtvMusicNowPlaying {
        id: nowPlaying
        parent: page.popupHost
        track: page.track
        artwork: page.art(page.track?.art, 1600)
        backdropArtwork: page.art(page.track?.art, 192)
        position: page.player?.position || 0
        duration: page.trackDuration
        playing: page.player?.playing || false
        canPlay: !!page.player
        canSeek: page.player?.seekable || false
        volume: page.player?.volume ?? 1
        shuffle: page.shuffle
        repeatMode: page.repeatMode
        statusMessage: page.playbackError || (page.startingTrack ? i18n("Starting playback…") : "")
        failed: page.playbackError !== ""
        onTogglePlayback: page.toggle()
        onStepRequested: direction => page.step(direction, false)
        onSeekRequested: value => page.seekTo(value)
        onVolumeRequested: value => { if (page.player) page.player.volume = value; }
        onShuffleRequested: page.setShuffle(!page.shuffle)
        onRepeatRequested: page.repeatMode = page.repeatMode === "None" ? "Playlist"
            : page.repeatMode === "Playlist" ? "Track" : "None"
        onLyricsRequested: (song, done, isCurrent) => {
            if (page.bridge) {
                const duration = song.duration || (!page.startingTrack ? (page.player?.duration || 0) / 1000 : 0);
                const metadata = Object.assign({}, song, { duration });
                Music.loadLyrics((data, callback) => page.send(data, callback), metadata, done, isCurrent);
            } else {
                done("", null);
            }
        }
        onClosed: {
            if (page.visible && page.returnFromPlayer?.visible) {
                page.returnFromPlayer.forceActiveFocus();
            } else if (page.visible) {
                settingsTab.forceActiveFocus();
            }
        }
    }
}
