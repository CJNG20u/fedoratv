// SPDX-License-Identifier: MIT
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import org.kde.bigscreen as Bigscreen

Controls.Popup {
    id: dialog
    property Item returnTo
    property var request
    property var state: ({})
    property bool starting: false
    property bool showingChanges: false
    property bool confirmingRestart: false
    readonly property bool busy: starting || !!state.busy

    anchors.centerIn: parent
    width: Math.min(parent.width * 0.8, 800)
    height: Math.min(parent.height * 0.8, 600)
    modal: true
    focus: true
    onOpened: {
        showingChanges = false;
        confirmingRestart = false;
        refresh();
        check.forceActiveFocus();
    }
    onClosed: if (returnTo && returnTo.visible) returnTo.forceActiveFocus()
    Bigscreen.BackHandler.enabled: opened
    Bigscreen.BackHandler.onActivated: close()

    function refresh() {
        request("status", "", (code, out) => {
            if (code === 0) {
                dialog.state = JSON.parse(out);
            }
        });
    }

    function start(action) {
        starting = true;
        request(action, action === "install" ? state.latest : "", code => {
            dialog.starting = false;
            if (code === 0) {
                dialog.refresh();
            } else {
                dialog.state = Object.assign({}, dialog.state, {
                    message: i18n("Could not start the user update service.")
                });
            }
        });
    }

    function move(from, direction) {
        const buttons = [check, changes, installUpdate, rollback, restart, confirmRestart]
            .filter(button => button.visible && button.enabled);
        const index = buttons.indexOf(from);
        const next = buttons[index + direction];
        if (next) {
            next.forceActiveFocus();
        }
    }

    Timer {
        interval: 1000
        running: dialog.opened
        repeat: true
        onTriggered: dialog.refresh()
    }

    component UpdateButton: Controls.Button {
        Layout.fillWidth: true
        Keys.onUpPressed: dialog.move(this, -1)
        Keys.onDownPressed: dialog.move(this, 1)
        Keys.onReturnPressed: clicked()
        Keys.onEnterPressed: clicked()
        Keys.onSelectPressed: clicked()
    }

    contentItem: ColumnLayout {
        Controls.Label { text: i18n("System Update"); font.pixelSize: 30 }
        Controls.Label { text: i18n("Installed: %1", dialog.state.installed || i18n("Unknown")) }
        Controls.Label { text: i18n("Latest: %1", dialog.state.latest || i18n("Check for updates")) }
        Controls.Label {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            text: dialog.state.message || ""
        }
        Controls.ProgressBar {
            Layout.fillWidth: true
            visible: dialog.busy
            indeterminate: true
        }
        UpdateButton {
            id: check
            text: i18n("Check for Updates")
            onClicked: if (!dialog.busy) dialog.start("check")
        }
        UpdateButton {
            id: changes
            visible: !!dialog.state.latest
            text: i18n("View Changes")
            onClicked: dialog.showingChanges = !dialog.showingChanges
        }
        UpdateButton {
            id: installUpdate
            visible: !!dialog.state.latest && dialog.state.latest !== dialog.state.installed
            text: i18n("Install Update")
            onClicked: if (!dialog.busy) dialog.start("install")
        }
        UpdateButton {
            id: rollback
            visible: !!dialog.state.rollback
            text: i18n("Rollback")
            onClicked: if (!dialog.busy) dialog.start("rollback")
        }
        UpdateButton {
            id: restart
            text: i18n("Restart Plasma…")
            onClicked: {
                if (!dialog.busy) {
                    dialog.confirmingRestart = true;
                    confirmRestart.forceActiveFocus();
                }
            }
        }
        UpdateButton {
            id: confirmRestart
            visible: dialog.confirmingRestart
            text: i18n("Confirm Plasma Restart")
            onClicked: {
                if (!dialog.busy) {
                    dialog.confirmingRestart = false;
                    restart.forceActiveFocus();
                    dialog.start("restart");
                }
            }
        }
        Controls.ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: dialog.showingChanges
            Controls.TextArea {
                readOnly: true
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                text: (dialog.state.changes || []).join("\n")
            }
        }
        Item { Layout.fillHeight: true; visible: !dialog.showingChanges }
    }
}
