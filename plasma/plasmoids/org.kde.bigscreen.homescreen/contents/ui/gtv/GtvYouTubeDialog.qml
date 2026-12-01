// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtQuick.Controls as QQC2
import org.kde.bigscreen as Bigscreen

QQC2.Popup {
    id: dialog

    required property var operation
    property Item returnTo: null
    property bool busy: false
    property bool personalized: false
    property bool saved: false
    property bool draft: false
    property Item lastAction: null
    property string status: ""
    readonly property real u: Math.max(0.6, Screen.height / 1080)

    anchors.centerIn: parent
    width: Math.min(800 * u, parent.width * 0.9)
    padding: 24 * u
    modal: true
    focus: true
    closePolicy: busy ? QQC2.Popup.NoAutoClose : QQC2.Popup.CloseOnEscape
    Bigscreen.BackHandler.enabled: dialog.opened
    Bigscreen.BackHandler.onActivated: if (!busy) close()

    onOpened: {
        pasteButton.forceActiveFocus();
        submit("status");
    }
    onClosed: {
        operation("discard", null);
        lastAction = null;
        if (returnTo?.visible) {
            returnTo.forceActiveFocus();
        }
        returnTo = null;
    }

    function restoreFocus() {
        (lastAction?.visible && lastAction.enabled ? lastAction : pasteButton).forceActiveFocus();
    }

    function message(code) {
        switch (code) {
        case "authenticated": return i18n("YouTube confirmed sign-in and returned personalized recommendations.");
        case "expired": return i18n("Your YouTube cookies have expired. Import or paste a fresh export.");
        case "missing_auth": return i18n("The export is missing YouTube sign-in cookies.");
        case "rejected": return i18n("YouTube rejected the session or returned a signed-out feed. Export fresh cookies.");
        case "unverified": return i18n("YouTube did not confirm sign-in. Public results do not count as authentication.");
        case "empty": return i18n("YouTube confirmed sign-in, but returned no supported home recommendations.");
        case "network": return i18n("Could not reach the YouTube feed. Requests will retry with backoff.");
        case "extraction": return i18n("Could not read the YouTube home feed.");
        case "invalid_cookies": return i18n("Use a valid Netscape-format cookies.txt export.");
        case "missing_gui": return i18n("Cookie entry requires the python3-pyqt6-base package.");
        case "storage": return i18n("Could not access private YouTube settings.");
        case "helper": return i18n("Could not start YouTube settings.");
        case "staged": return i18n("Cookies loaded. Test them or Save to enable recommendations.");
        case "saved": return i18n("Cookies saved and personalized recommendations enabled.");
        case "enabled": return i18n("Personalized recommendations enabled.");
        case "disabled": return i18n("Personalized recommendations disabled.");
        case "cleared": return i18n("YouTube cookies and cached recommendations cleared.");
        case "ready": return i18n("Cookies saved. Use Test to check authentication.");
        case "no_cookies": return i18n("Paste or import YouTube cookies to get personalized recommendations.");
        default: return "";
        }
    }

    function submit(action) {
        if (busy) {
            return;
        }
        busy = true;
        operation(action, result => {
            busy = false;
            if (result.saved !== undefined) {
                saved = result.saved;
                draft = result.draft;
                personalized = result.enabled;
            }
            if (result.code !== "cancelled") {
                status = message(result.code);
            }
            restoreFocus();
        });
    }

    contentItem: Column {
        spacing: 5 * dialog.u
        Keys.onBackPressed: if (!dialog.busy) dialog.close()

        function move(direction) {
            const actions = [pasteButton, importButton, testButton, saveButton, toggleButton,
                clearButton, closeButton].filter(action => action.enabled);
            const index = actions.findIndex(action => action.activeFocus);
            actions[(index + direction + actions.length) % actions.length].forceActiveFocus();
        }

        Keys.onUpPressed: move(-1)
        Keys.onDownPressed: move(1)
        Keys.onLeftPressed: move(-1)
        Keys.onRightPressed: move(1)

        QQC2.Label {
            text: i18n("YouTube recommendations")
            font.pixelSize: 30 * dialog.u
        }
        QQC2.Label {
            width: parent.width
            wrapMode: Text.WordWrap
            textFormat: Text.PlainText
            text: dialog.busy ? i18n("Working…") : dialog.status
        }
        GtvTab {
            id: pasteButton
            text: i18n("Paste Cookies")
            onActiveFocusChanged: if (activeFocus) dialog.lastAction = this
            onActivated: dialog.submit("paste")
        }
        GtvTab {
            id: importButton
            text: i18n("Import cookies.txt")
            onActiveFocusChanged: if (activeFocus) dialog.lastAction = this
            onActivated: dialog.submit("import")
        }
        GtvTab {
            id: testButton
            text: i18n("Test")
            onActiveFocusChanged: if (activeFocus) dialog.lastAction = this
            onActivated: dialog.submit("test")
        }
        GtvTab {
            id: saveButton
            text: i18n("Save")
            onActiveFocusChanged: if (activeFocus) dialog.lastAction = this
            enabled: dialog.draft
            onActivated: dialog.submit("save")
        }
        GtvTab {
            id: toggleButton
            text: dialog.personalized ? i18n("Disable personalized recommendations")
                : i18n("Enable personalized recommendations")
            onActiveFocusChanged: if (activeFocus) dialog.lastAction = this
            enabled: dialog.saved
            onActivated: dialog.submit("toggle")
        }
        GtvTab {
            id: clearButton
            text: i18n("Clear")
            onActiveFocusChanged: if (activeFocus) dialog.lastAction = this
            onActivated: dialog.submit("clear")
        }
        GtvTab {
            id: closeButton
            text: i18n("Close")
            onActiveFocusChanged: if (activeFocus) dialog.lastAction = this
            onActivated: if (!dialog.busy) dialog.close()
        }
    }
}
