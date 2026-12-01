// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
pragma ComponentBehavior: Bound
import QtQuick

Loader {
    id: loader
    required property var host
    required property var rows
    required property var commands
    required property var metadata
    property var featuredGames: []
    property string feedStatus
    property bool retryDiscovery: false
    signal retryRequested()
    readonly property bool keyboardOpen: steamPage?.keyboardOpen ?? false
    readonly property GtvSteamPage steamPage: item as GtvSteamPage

    function focusFirst() {
        return steamPage?.focusFirst() ?? false;
    }

    function focusGame(id) {
        steamPage?.focusGame(id);
    }

    sourceComponent: GtvSteamPage {
        host: loader.host
        rows: loader.rows
        commands: loader.commands
        metadata: loader.metadata
        featuredGames: loader.featuredGames
        feedStatus: loader.feedStatus
        retryDiscovery: loader.retryDiscovery
        onRetryRequested: loader.retryRequested()
    }
}
