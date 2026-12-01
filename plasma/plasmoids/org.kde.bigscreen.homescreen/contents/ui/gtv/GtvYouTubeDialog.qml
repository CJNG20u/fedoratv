// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Window
import QtQuick.Controls as QQC2
import org.kde.bigscreen as Bigscreen

QQC2.Popup {
    id: dialog

    required property var operation
    property string server
    property Item returnTo: null
    property bool busy: false
    property string status: ""
    readonly property real u: Math.max(0.6, Screen.height / 1080)

    signal serverSaved(string value)

    anchors.centerIn: parent
    width: Math.min(800 * u, parent.width * 0.8)
    padding: 28 * u
    modal: true
    focus: true
    closePolicy: QQC2.Popup.CloseOnEscape | QQC2.Popup.CloseOnPressOutside
    Bigscreen.BackHandler.onActivated: close()

    onOpened: {
        serverField.text = server;
        status = "";
        serverField.forceActiveFocus();
    }
    onClosed: {
        if (returnTo) {
            returnTo.forceActiveFocus();
            returnTo = null;
        }
    }

    function submit(action) {
        if (busy) {
            return;
        }
        const value = action === "reset" ? "" : serverField.text.trim();
        if (!value && action !== "reset") {
            status = i18n("Enter an HTTP or HTTPS server URL.");
            return;
        }
        busy = true;
        status = "";
        operation(action === "reset" ? "save" : action, value, (code, out) => {
            dialog.busy = false;
            if (code === 0 && action !== "test") {
                dialog.serverSaved(out.trim());
                serverField.text = dialog.server;
            }
            if (action === "test") {
                dialog.status = code === 0 ? i18n("Connected to xLab YT.") : i18n("Could not connect to xLab YT.");
            } else {
                dialog.status = code === 0 ? i18n("Saved.") : i18n("Could not save the server URL.");
            }
        });
    }

    component ActionButton: QQC2.Button {
        id: button
        Keys.onPressed: event => {
            if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Select].includes(event.key)) {
                event.accepted = true;
                if (!event.isAutoRepeat) {
                    button.clicked();
                }
            }
        }
    }

    contentItem: ColumnLayout {
        spacing: 16 * dialog.u

        QQC2.Label {
            text: i18n("xLab YT server")
            font.pixelSize: 32 * dialog.u
        }
        QQC2.TextField {
            id: serverField
            Layout.fillWidth: true
            placeholderText: "http://192.168.1.100:5000/?tv=1"
            selectByMouse: true
            inputMethodHints: Qt.ImhUrlCharactersOnly
            font.pixelSize: 25 * dialog.u
            KeyNavigation.down: testButton
            onAccepted: testButton.forceActiveFocus()
        }
        RowLayout {
            ActionButton {
                id: testButton
                text: i18n("Test Connection")
                KeyNavigation.up: serverField
                KeyNavigation.right: saveButton
                onClicked: dialog.submit("test")
            }
            ActionButton {
                id: saveButton
                text: i18n("Save")
                KeyNavigation.up: serverField
                KeyNavigation.left: testButton
                KeyNavigation.right: resetButton
                onClicked: dialog.submit("save")
            }
            ActionButton {
                id: resetButton
                text: i18n("Reset")
                KeyNavigation.up: serverField
                KeyNavigation.left: saveButton
                onClicked: dialog.submit("reset")
            }
        }
        QQC2.Label {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            text: dialog.busy ? i18n("Working…") : dialog.status
        }
    }
}
