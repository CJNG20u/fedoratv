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

    Gtv.GtvMusicPage {
        id: music
        anchors.fill: parent
        popupHost: scene
        sideMargin: 30
        contentTop: 35
    }

    TestCase {
        name: "Music"
        when: windowShown

        function init() {
            music.generation = "test";
            music.section = "playlists";
            music.items = [
                { id: "42", kind: "song", name: "First Track", artist: "Artist", album: "Album", duration: 227 },
                { id: "37", kind: "song", name: "Second Track", duration: 187 },
                { id: "42", kind: "song", name: "First Track", duration: 227 }
            ];
        }

        function cleanup() {
            music.resetPlayback();
            music.generation = "";
            music.items = [];
        }

        function test_keyboardSelectionAndBack() {
            const library = findChild(music, "musicLibrary");
            library.forceActiveFocus();
            tryVerify(() => library.listView.currentItem?.activeFocus);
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
            tryVerify(() => library.listView.currentItem?.activeFocus);
            music.switchSection("queue");
            compare(music.items.length, 3);
            compare(music.queueIndex, 2);
        }

        function test_mouseSelectionAndPlaybackError() {
            const library = findChild(music, "musicLibrary");
            tryVerify(() => library.listView.itemAtIndex(0) !== null);
            const item = library.listView.itemAtIndex(0);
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
