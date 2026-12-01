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
    }
}
