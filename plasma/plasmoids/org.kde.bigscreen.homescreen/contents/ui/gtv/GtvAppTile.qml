// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT

import QtQuick

Item {
    id: tile

    signal activated()
    signal menuRequested()
    signal pointerSelected()

    property bool menuOnHold: false
    property int heldKey: 0

    function isActivationKey(key) {
        return key === Qt.Key_Return || key === Qt.Key_Enter
            || key === Qt.Key_Select || key === Qt.Key_Space;
    }

    function cancelKeyHold() {
        heldKey = 0;
        holdTimer.stop();
    }

    onActiveFocusChanged: if (!activeFocus) cancelKeyHold()
    onVisibleChanged: if (!visible) cancelKeyHold()
    onEnabledChanged: if (!enabled) cancelKeyHold()

    Keys.onPressed: event => {
        if (tile.isActivationKey(event.key)) {
            event.accepted = true;
            if (!event.isAutoRepeat && !tile.heldKey) {
                if (tile.menuOnHold) {
                    tile.heldKey = event.key;
                    holdTimer.start();
                } else {
                    tile.activated();
                }
            }
        } else if (event.key === Qt.Key_Menu || event.key === Qt.Key_Context1) {
            event.accepted = true;
            if (!event.isAutoRepeat) {
                tile.cancelKeyHold();
                tile.menuRequested();
            }
        }
    }

    Keys.onReleased: event => {
        if (!tile.isActivationKey(event.key)) {
            return;
        }
        event.accepted = true;
        if (!event.isAutoRepeat && tile.heldKey === event.key) {
            tile.cancelKeyHold();
            tile.activated();
        }
    }

    Timer {
        id: holdTimer
        interval: 500
        onTriggered: {
            tile.cancelKeyHold();
            tile.menuRequested();
        }
    }

    TapHandler {
        function selectTile() {
            tile.cancelKeyHold();
            tile.pointerSelected();
            tile.forceActiveFocus(Qt.MouseFocusReason);
        }
        onTapped: {
            selectTile();
            tile.activated();
        }
        onLongPressed: {
            selectTile();
            tile.menuRequested();
        }
    }
}
