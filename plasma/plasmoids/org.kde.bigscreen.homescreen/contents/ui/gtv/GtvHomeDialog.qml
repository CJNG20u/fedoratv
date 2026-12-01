// SPDX-License-Identifier: MIT
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import org.kde.bigscreen as Bigscreen

Controls.Popup {
    id: dialog

    property Item returnTo
    property var rows: []
    property var hiddenIds: []
    signal toggle(string id)
    signal move(string id, int step)
    signal reset()

    anchors.centerIn: parent
    width: Math.min(parent.width * 0.75, 760)
    height: Math.min(parent.height * 0.8, 640)
    modal: true
    focus: true
    onOpened: choices.forceActiveFocus()
    onClosed: if (returnTo && returnTo.visible) returnTo.forceActiveFocus()
    Bigscreen.BackHandler.enabled: opened
    Bigscreen.BackHandler.onActivated: close()

    contentItem: ColumnLayout {
        Controls.Label { text: i18n("Customize Home"); font.pixelSize: 30 }
        Controls.Label {
            text: i18n("OK shows or hides a row. Left and Right move it up or down.")
            wrapMode: Text.WordWrap
            Layout.fillWidth: true
        }
        ListView {
            id: choices
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            keyNavigationEnabled: true
            model: dialog.rows.concat([
                { id: "hero", title: i18n("Immersive hero") },
                { id: "previews", title: i18n("Hero previews") },
                { id: "tabLive", title: i18n("Live tab") },
                { id: "tabGames", title: i18n("Steam tab") },
                { id: "tabMusic", title: i18n("Music tab") },
                { id: "tabStore", title: i18n("Store tab") },
                { id: "reset", title: i18n("Restore default layout") }
            ])
            function apply(index) {
                const option = model[index];
                if (option.id === "reset") {
                    dialog.reset();
                } else {
                    dialog.toggle(option.id);
                }
            }
            function reorder(step) {
                if (currentIndex >= 0 && currentIndex < dialog.rows.length
                        && currentIndex + step >= 0 && currentIndex + step < dialog.rows.length) {
                    const target = currentIndex + step;
                    dialog.move(model[currentIndex].id, step);
                    currentIndex = target;
                }
            }
            Keys.onLeftPressed: reorder(-1)
            Keys.onRightPressed: reorder(1)
            Keys.onPressed: event => {
                if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Select, Qt.Key_Space].includes(event.key)) {
                    event.accepted = true;
                    if (!event.isAutoRepeat && currentIndex >= 0) {
                        apply(currentIndex);
                    }
                }
            }
            delegate: Controls.ItemDelegate {
                required property var modelData
                required property int index
                width: choices.width
                highlighted: choices.currentIndex === index
                focusPolicy: Qt.NoFocus
                text: modelData.id === "reset" ? modelData.title : i18n("%1  ·  %2", modelData.title,
                    dialog.hiddenIds.includes(modelData.id) ? i18n("Hidden") : i18n("Shown"))
                onClicked: {
                    choices.currentIndex = index;
                    choices.apply(index);
                }
            }
        }
    }
}
