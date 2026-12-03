// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
import QtQuick
import QtMultimedia

MediaPlayer {
    id: player
    signal ended()
    signal unavailable(bool unsupportedFormat)
    property alias volume: output.volume
    readonly property bool playing: playbackState === MediaPlayer.PlayingState
    readonly property bool paused: playbackState === MediaPlayer.PausedState
    audioOutput: AudioOutput { id: output }
    onMediaStatusChanged: if (mediaStatus === MediaPlayer.EndOfMedia) player.ended()
    onErrorOccurred: error => player.unavailable(error === MediaPlayer.FormatError)
}
