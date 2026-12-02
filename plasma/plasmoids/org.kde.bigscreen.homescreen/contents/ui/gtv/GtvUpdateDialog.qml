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
    property int statusRequest: 0
    property string view: "actions"
    property string pendingAction: ""
    property string pendingRevision: ""
    property UpdateButton preferredButton: null
    readonly property real u: Math.max(0.6, Screen.height / 1080)
    readonly property bool busy: starting || !!state.busy
    readonly property bool installAvailable: !!state.latest && state.latest !== state.installed
    readonly property bool canConfirm: !busy && (
        (pendingAction === "install" && installAvailable && state.latest === pendingRevision)
        || (pendingAction === "rollback" && !!state.rollback)
        || pendingAction === "restart")
    readonly property var availableButtons: {
        var buttons = view === "actions" ? [check, installUpdate, changes, rollback, restart, closeButton]
            : view === "changes" ? [done] : [cancel, confirm];
        return buttons.filter(button => button.visible && button.enabled);
    }

    anchors.centerIn: parent
    width: Math.min(parent.width * 0.88, 800 * u)
    height: Math.min(parent.height * 0.9, (view === "changes" ? changesPage.implicitHeight
        : actionColumn.implicitHeight) + topPadding + bottomPadding)
    padding: 24 * u
    modal: true
    focus: true
    closePolicy: Controls.Popup.NoAutoClose

    onAboutToShow: {
        view = "actions";
        pendingAction = "";
        preferredButton = null;
        actionScroll.contentY = 0;
    }
    onOpened: {
        syncFocus(true);
        if (!starting)
            refresh(false);
    }
    onClosed: if (returnTo && returnTo.visible) returnTo.forceActiveFocus()
    onAvailableButtonsChanged: Qt.callLater(dialog.syncFocus)
    Bigscreen.BackHandler.enabled: visible
    Bigscreen.BackHandler.onActivated: goBack()

    function refresh(finishStarting) {
        const serial = ++statusRequest;
        request("status", "", (code, out) => {
            if (serial !== dialog.statusRequest)
                return;
            if (code === 0)
                dialog.state = JSON.parse(out);
            if (finishStarting)
                dialog.starting = false;
        });
    }

    function start(action, revision) {
        if (busy)
            return;
        starting = true;
        ++statusRequest;
        request(action, revision, code => {
            if (code === 0) {
                dialog.refresh(true);
            } else {
                dialog.state = Object.assign({}, dialog.state, {
                    message: i18n("Could not start the user update service.")
                });
                dialog.starting = false;
            }
        });
    }

    function ask(action) {
        pendingAction = action;
        pendingRevision = action === "install" ? state.latest : "";
        view = "confirmation";
        actionScroll.contentY = 0;
        syncFocus();
    }

    function goBack() {
        if (view === "actions") {
            close();
        } else {
            view = "actions";
            pendingAction = "";
            syncFocus();
        }
    }

    function syncFocus(first) {
        if (!opened || !availableButtons.length)
            return;
        // Keep the preferred action while it is temporarily disabled by an update.
        const button = first ? availableButtons[0]
            : availableButtons.includes(preferredButton) ? preferredButton
            : (availableButtons.find(item => item.activeFocus) || availableButtons[0]);
        button.forceActiveFocus();
        Qt.callLater(dialog.revealFocusedButton);
    }

    function revealFocusedButton() {
        if (!opened || view === "changes")
            return;
        const button = availableButtons.find(item => item.activeFocus);
        if (!button)
            return;
        const top = button.mapToItem(actionScroll.contentItem, 0, 0).y;
        const bottom = top + button.height;
        if (top < actionScroll.contentY)
            actionScroll.contentY = top;
        else if (bottom > actionScroll.contentY + actionScroll.height)
            actionScroll.contentY = bottom - actionScroll.height;
    }

    function move(direction) {
        if (!availableButtons.length)
            return;
        const index = availableButtons.findIndex(button => button.activeFocus);
        const next = index < 0 ? (direction > 0 ? 0 : availableButtons.length - 1)
            : (index + direction + availableButtons.length) % availableButtons.length;
        const button = availableButtons[next];
        if (view === "actions")
            preferredButton = button;
        button.forceActiveFocus();
        revealFocusedButton();
    }

    function isActivationKey(key) {
        return key === Qt.Key_Select || key === Qt.Key_Return
            || key === Qt.Key_Enter || key === Qt.Key_Space;
    }

    Timer {
        interval: 1000
        running: dialog.opened && !dialog.starting
        repeat: true
        onTriggered: dialog.refresh(false)
    }

    component UpdateLabel: Controls.Label {
        Layout.fillWidth: true
        font.pixelSize: 22 * dialog.u
        wrapMode: Text.Wrap
    }

    component UpdateButton: Controls.Button {
        id: button
        Layout.fillWidth: true
        Layout.minimumHeight: 54 * dialog.u
        font.pixelSize: 23 * dialog.u
        focusPolicy: Qt.ClickFocus
        hoverEnabled: true
        contentItem: Text {
            text: button.text
            font: button.font
            color: button.enabled ? "#ffffff" : "#d4d8e0"
            textFormat: Text.PlainText
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
        }
        background: Rectangle {
            radius: 12 * dialog.u
            color: !button.enabled ? "#20232a"
                : button.down ? "#454b57" : button.activeFocus || button.hovered ? "#343943" : "#252932"
            border.width: button.activeFocus ? Math.max(2, 2.5 * dialog.u) : 0
            border.color: "white"
        }
        onPressed: {
            if (dialog.view === "actions")
                dialog.preferredButton = button;
        }
        Keys.onPressed: event => {
            if (dialog.isActivationKey(event.key)) {
                event.accepted = true;
                if (!event.isAutoRepeat && button.enabled) {
                    if (dialog.view === "actions")
                        dialog.preferredButton = button;
                    button.clicked();
                }
            }
        }
    }

    contentItem: FocusScope {
        // Handle directional keys and Tab inside the popup, even at either end.
        Keys.onPressed: event => {
            switch (event.key) {
            case Qt.Key_Back:
            case Qt.Key_Escape:
                if (!event.isAutoRepeat)
                    dialog.goBack();
                break;
            case Qt.Key_Up:
            case Qt.Key_Down:
                const direction = event.key === Qt.Key_Up ? -1 : 1;
                if (dialog.view === "changes")
                    changeScroll.scrollBy(direction * 44 * dialog.u);
                else
                    dialog.move(direction);
                break;
            case Qt.Key_Tab:
            case Qt.Key_Backtab:
                dialog.move(event.key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier) ? -1 : 1);
                break;
            case Qt.Key_PageUp:
            case Qt.Key_PageDown:
                if (dialog.view === "changes")
                    changeScroll.scrollBy(event.key === Qt.Key_PageUp ? -changeScroll.height : changeScroll.height);
                break;
            case Qt.Key_Left:
            case Qt.Key_Right:
                break;
            default:
                if (!dialog.isActivationKey(event.key))
                    return;
            }
            event.accepted = true;
        }
        Keys.onReleased: event => {
            if (dialog.isActivationKey(event.key))
                event.accepted = true;
        }

        Flickable {
            id: actionScroll
            anchors.fill: parent
            visible: dialog.view !== "changes"
            clip: true
            contentWidth: width
            contentHeight: actionColumn.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            onHeightChanged: Qt.callLater(dialog.revealFocusedButton)
            Controls.ScrollBar.vertical: Controls.ScrollBar { focusPolicy: Qt.NoFocus }

            ColumnLayout {
                id: actionColumn
                width: actionScroll.width - 12 * dialog.u
                spacing: 10 * dialog.u

                UpdateLabel {
                    text: dialog.view === "actions" ? i18n("System Update")
                        : dialog.pendingAction === "install" ? i18n("Install Update?")
                        : dialog.pendingAction === "rollback" ? i18n("Roll Back?")
                        : i18n("Restart Plasma?")
                    font.pixelSize: 34 * dialog.u
                    font.bold: true
                }
                ColumnLayout {
                    visible: dialog.view === "actions"
                    Layout.fillWidth: true
                    spacing: 10 * dialog.u

                    UpdateLabel {
                        text: i18n("Installed: %1", dialog.state.installed
                            ? dialog.state.installed.slice(0, 12) : i18n("Unknown"))
                    }
                    UpdateLabel {
                        text: i18n("Latest: %1", dialog.state.latest
                            ? dialog.state.latest.slice(0, 12) : i18n("Check for updates"))
                    }
                    UpdateLabel {
                        visible: !!text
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
                        enabled: !dialog.busy
                        onClicked: dialog.start("check", "")
                    }
                    UpdateButton {
                        id: installUpdate
                        visible: dialog.installAvailable
                        enabled: !dialog.busy
                        text: i18n("Install Update")
                        onClicked: dialog.ask("install")
                    }
                    UpdateButton {
                        id: changes
                        visible: !!dialog.state.latest
                        text: i18n("View Changes")
                        onClicked: {
                            dialog.view = "changes";
                            changeScroll.contentY = 0;
                            dialog.syncFocus();
                        }
                    }
                    UpdateButton {
                        id: rollback
                        visible: !!dialog.state.rollback
                        enabled: !dialog.busy
                        text: i18n("Rollback")
                        onClicked: dialog.ask("rollback")
                    }
                    UpdateButton {
                        id: restart
                        enabled: !dialog.busy
                        text: i18n("Restart Plasma…")
                        onClicked: dialog.ask("restart")
                    }
                    UpdateButton {
                        id: closeButton
                        text: i18n("Close")
                        onClicked: dialog.close()
                    }
                }
                ColumnLayout {
                    visible: dialog.view === "confirmation"
                    Layout.fillWidth: true
                    spacing: 10 * dialog.u

                    UpdateLabel {
                        text: dialog.pendingAction === "install"
                            ? i18n("Install Fedora TV update %1?", dialog.pendingRevision.slice(0, 12))
                            : dialog.pendingAction === "rollback"
                                ? i18n("Restore the previous Fedora TV installation?")
                                : i18n("Restart the Plasma session interface now?")
                    }
                    UpdateButton {
                        id: cancel
                        text: i18n("Cancel")
                        onClicked: dialog.goBack()
                    }
                    UpdateButton {
                        id: confirm
                        enabled: dialog.canConfirm
                        text: dialog.pendingAction === "install" ? i18n("Install Update")
                            : dialog.pendingAction === "rollback" ? i18n("Roll Back")
                            : i18n("Restart Plasma")
                        onClicked: {
                            if (dialog.canConfirm) {
                                dialog.start(dialog.pendingAction, dialog.pendingRevision);
                                dialog.goBack();
                            }
                        }
                    }
                }
            }
        }

        ColumnLayout {
            id: changesPage
            anchors.fill: parent
            visible: dialog.view === "changes"
            spacing: 12 * dialog.u

            UpdateLabel {
                text: i18n("Changes")
                font.pixelSize: 34 * dialog.u
                font.bold: true
            }
            Flickable {
                id: changeScroll
                objectName: "updateChangelog"
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredHeight: Math.min(changeText.implicitHeight, 510 * dialog.u)
                clip: true
                contentWidth: width
                contentHeight: changeText.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                Controls.ScrollBar.vertical: Controls.ScrollBar { focusPolicy: Qt.NoFocus }

                function scrollBy(offset) {
                    contentY = Math.max(0, Math.min(contentHeight - height, contentY + offset));
                }

                UpdateLabel {
                    id: changeText
                    width: changeScroll.width - 12 * dialog.u
                    textFormat: Text.PlainText
                    text: (dialog.state.changes || []).join("\n\n") || i18n("No changes to display.")
                }
            }
            UpdateButton {
                id: done
                text: i18n("Done")
                onClicked: dialog.goBack()
            }
        }
    }
}
