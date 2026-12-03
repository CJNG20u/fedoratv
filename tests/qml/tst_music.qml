// SPDX-License-Identifier: MIT
import QtQuick
import QtTest
import "../../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui/gtv" as Gtv
import "../../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui/gtv/music.js" as MusicLogic

Item {
    id: scene
    width: 1000
    height: 700
    function i18n(message) { return message; }
    property var requests: []

    function libraryResponse(request) {
        requests.push(request);
        if (request.action === "getAlbumList2" && request.parameters.type === "newest") {
            const count = request.parameters.offset ? 2 : 20;
            const start = request.parameters.offset;
            return { albumList2: { album: Array.from({ length: count }, (_, index) => ({
                id: "album-" + (start + index), name: "Album " + (start + index), artist: "Artist", coverArt: "cover"
            })) } };
        }
        if (request.action === "browseSongs") {
            return { songs: [{ id: "42", title: "First Track", artist: "Artist", duration: 227 }] };
        }
        if (request.action === "getPlaylists") {
            return { playlists: { playlist: [{ id: "pl-7", name: "Road Trip", owner: "Test", songCount: 4 }] } };
        }
        return {};
    }

    Gtv.GtvMusicPage {
        id: music
        anchors.fill: parent
        popupHost: scene
        sideMargin: 30
        contentTop: 35
        libraryRequest: (request, done) => done("", scene.libraryResponse(request))
    }

    Gtv.GtvMusicNowPlaying {
        id: lyricsPlayer
        parent: scene
        property var completeLyrics
        onLyricsRequested: (song, done) => completeLyrics = done
        onSeekRequested: value => position = value
    }

    TestCase {
        name: "Music"
        when: windowShown

        function init() {
            music.resetLibrary();
            scene.requests = [];
            music.generation = "test";
            music.section = "playlists";
            music.items = [
                { id: "42", kind: "song", name: "First Track", artist: "Artist", album: "Album", duration: 227 },
                { id: "37", kind: "song", name: "Second Track", duration: 187 },
                { id: "42", kind: "song", name: "First Track", duration: 227 }
            ];
        }

        function test_overviewRendersShelvesReusesPageAndRestoresFocus() {
            scene.height = 420;
            music.resetLibrary();
            music.loadOverview();
            const feature = findChild(music, "musicFeatured");
            const newest = findChild(music, "musicShelf_newest");
            const songs = findChild(music, "musicShelf_songs");
            const recent = findChild(music, "musicShelf_recent");
            const overview = findChild(music, "musicOverview");
            tryVerify(() => feature.visible && newest.visible && songs.visible);
            verify(!recent.visible);
            compare(newest.entries.length, 8);
            verify(songs.compact);
            compare(scene.requests.length, 8);
            feature.forceActiveFocus();
            keyClick(Qt.Key_Down);
            verify(newest.activeFocus);
            keyClick(Qt.Key_Down);
            verify(songs.activeFocus);
            tryVerify(() => overview.contentY > 0);
            keyClick(Qt.Key_Up);
            verify(newest.activeFocus);
            const seeAll = findChild(newest, "musicSeeAll");
            for (let index = 0; index < newest.entries.length; ++index) {
                keyClick(Qt.Key_Right);
            }
            verify(seeAll.activeFocus);
            keyClick(Qt.Key_Return);
            compare(music.section, "newest");
            compare(scene.requests.length, 8);
            const library = findChild(music, "musicLibrary");
            tryCompare(library, "count", 20);
            library.forceActiveFocus();
            library.currentIndex = 19;
            tryCompare(library, "count", 22);
            compare(library.currentIndex, 19);
            compare(scene.requests[8].parameters.offset, 20);
            keyClick(Qt.Key_Escape);
            compare(music.section, "overview");
            tryVerify(() => seeAll.activeFocus);
        }

        function test_miniPlayerOpensExistingPlayerAndKeepsQueue() {
            music.choose(music.items[0], 0);
            const popup = findChild(music, "musicNowPlaying");
            tryCompare(popup, "opened", true);
            keyClick(Qt.Key_Back);
            tryCompare(popup, "visible", false);
            const mini = findChild(music, "musicMiniPlayer");
            const miniTrack = findChild(mini, "musicMiniTrack");
            verify(mini.visible);
            const serial = music.trackSerial;
            const source = music.player?.source;
            miniTrack.forceActiveFocus();
            keyClick(Qt.Key_Return);
            tryCompare(popup, "opened", true);
            compare(music.trackSerial, serial);
            compare(music.player?.source, source);
            keyClick(Qt.Key_Escape);
            tryCompare(popup, "visible", false);
            verify(miniTrack.activeFocus);
            findChild(mini, "musicMiniNext").forceActiveFocus();
            keyClick(Qt.Key_Select);
            compare(music.track.id, "37");
            compare(music.queue.length, 3);
            verify(!popup.opened);
        }

        function cleanup() {
            scene.height = 700;
            lyricsPlayer.close();
            tryCompare(lyricsPlayer, "visible", false);
            lyricsPlayer.canSeek = false;
            lyricsPlayer.canPlay = false;
            music.resetPlayback();
            tryCompare(findChild(music, "musicNowPlaying"), "visible", false);
            music.generation = "";
            music.items = [];
        }

        function test_lyricsNavigationKeepsCurrentTrackAndHandlesMissingArtwork() {
            music.choose(music.items[0], 0);
            const popup = findChild(music, "musicNowPlaying");
            tryCompare(popup, "opened", true);
            verify(findChild(popup, "musicArtworkFallback").visible);
            const lyrics = findChild(popup, "musicLyricsButton");
            const source = music.player?.source;
            const serial = music.trackSerial;
            lyrics.forceActiveFocus();
            keyClick(Qt.Key_Select);
            verify(findChild(popup, "musicLyricsPanel").visible);
            compare(findChild(popup, "musicLyricsStatus").text, "Lyrics unavailable");
            keyClick(Qt.Key_Back);
            verify(popup.opened);
            verify(lyrics.activeFocus);
            keyClick(Qt.Key_Escape);
            tryCompare(popup, "opened", false);
            compare(music.trackSerial, serial);
            compare(music.track.id, "42");
            compare(music.player?.source, source);
        }

        function test_lyricsLoadingHighlightAndTrackChange() {
            lyricsPlayer.track = { id: "42", name: "First Track" };
            lyricsPlayer.position = 0;
            lyricsPlayer.open();
            tryCompare(lyricsPlayer, "opened", true);
            const button = findChild(lyricsPlayer, "musicLyricsButton");
            mouseClick(button, button.width / 2, button.height / 2);
            verify(findChild(lyricsPlayer, "musicLyricsStatus").text.includes("Loading lyrics"));
            const stale = lyricsPlayer.completeLyrics;
            lyricsPlayer.track = { id: "43", name: "Second Track" };
            stale("", { synced: false, lines: [{ text: "Previous track" }] });
            compare(lyricsPlayer.lyrics, null);
            const lines = Array.from({ length: 30 }, (_, index) => ({ text: "Line " + index, start: 1000 * index }));
            lyricsPlayer.completeLyrics("", { synced: true, lines });
            tryCompare(lyricsPlayer, "activeLyric", 0);
            const view = findChild(lyricsPlayer, "musicLyricsLines");
            lyricsPlayer.position = 22000;
            tryCompare(lyricsPlayer, "activeLyric", 22);
            tryVerify(() => view.contentY > 0);
            verify(view.itemAtIndex(22).current);
            lyricsPlayer.position = 0;
            tryVerify(() => view.atYBeginning);
            keyClick(Qt.Key_Escape);
            verify(lyricsPlayer.opened);
            verify(button.activeFocus);
        }

        function test_transportDpadAndSeek() {
            lyricsPlayer.track = { id: "42", name: "First Track" };
            lyricsPlayer.canPlay = true;
            lyricsPlayer.canSeek = true;
            lyricsPlayer.duration = 60000;
            lyricsPlayer.position = 10000;
            lyricsPlayer.open();
            tryCompare(lyricsPlayer, "opened", true);
            const play = findChild(lyricsPlayer, "musicPlayPause");
            const next = findChild(lyricsPlayer, "musicNext");
            tryVerify(() => play.activeFocus);
            keyClick(Qt.Key_Right);
            verify(next.activeFocus);
            keyClick(Qt.Key_Up);
            const seek = findChild(lyricsPlayer, "musicSeek");
            verify(seek.activeFocus);
            keyClick(Qt.Key_Right);
            compare(lyricsPlayer.position, 15000);
            keyClick(Qt.Key_Down);
            verify(play.activeFocus);
        }

        function test_keyboardSelectionAndBack() {
            const library = findChild(music, "musicLibrary");
            library.forceActiveFocus();
            tryVerify(() => library.currentItem?.activeFocus);
            keyClick(Qt.Key_Right);
            keyClick(Qt.Key_Select);
            const popup = findChild(music, "musicNowPlaying");
            tryCompare(popup, "opened", true);
            compare(music.track.id, "37");
            compare(music.trackDuration, 187000);
            const next = findChild(popup, "musicNext");
            next.forceActiveFocus();
            keyClick(Qt.Key_Return);
            compare(music.queueIndex, 2);
            compare(music.track.id, "42");
            keyClick(Qt.Key_Back);
            tryCompare(popup, "opened", false);
            tryVerify(() => library.currentItem?.activeFocus);
            music.switchSection("queue");
            compare(music.items.length, 3);
            compare(music.queueIndex, 2);
        }

        function test_mouseSelectionAndPlaybackError() {
            const library = findChild(music, "musicLibrary");
            tryVerify(() => library.itemAtIndex(0) !== null);
            const item = library.itemAtIndex(0);
            mouseClick(item, item.width / 2, item.height / 2);
            const popup = findChild(music, "musicNowPlaying");
            tryCompare(popup, "opened", true);
            compare(music.track.id, "42");
            music.playbackFailed(true);
            verify(music.playbackError.includes("audio codecs"));
            const back = findChild(popup, "musicBack");
            mouseClick(back, back.width / 2, back.height / 2);
            tryCompare(popup, "opened", false);
            compare(music.track.id, "42");
        }

        function test_searchAndArtistResponsesInQmlRuntime() {
            const search = MusicLogic.unpack({ action: "search3" }, { searchResult3: {
                song: [{ id: "42", title: "First Track", coverArt: "42" }],
                album: [{ id: "al-WyJBcnRpc3QiLCJBbGJ1bSJd", name: "Album" }],
                artist: [{ id: "ar-QXJ0aXN0", name: "Artist" }]
            } });
            compare(search.items.map(item => item.kind).join(","), "song,album,artist");
            const artists = MusicLogic.unpack({ action: "getArtists" }, { artists: {
                index: [{ name: "A", artist: [{ id: "ar-QXJ0aXN0", name: "Artist" }] }]
            } });
            compare(artists.items[0].name, "Artist");
        }
    }
}
