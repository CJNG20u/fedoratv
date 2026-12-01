// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import org.kde.bigscreen as Bigscreen

QQC2.TextField {
    id: field
    readonly property alias keyboardOpen: keyboard.opened
    signal navigateUp()
    signal navigateDown()

    Keys.onUpPressed: field.navigateUp()
    Keys.onDownPressed: field.navigateDown()
    Keys.onReturnPressed: keyboard.open()
    Keys.onEnterPressed: keyboard.open()
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Select) {
            event.accepted = true;
            if (!event.isAutoRepeat) {
                keyboard.open();
            }
        }
    }

    QQC2.Popup {
        id: keyboard
        parent: QQC2.Overlay.overlay
        anchors.centerIn: parent
        modal: true
        focus: true
        closePolicy: QQC2.Popup.CloseOnEscape | QQC2.Popup.CloseOnPressOutside
        onOpened: {
            keys.currentIndex = 0;
            keys.forceActiveFocus();
        }
        onClosed: if (field.visible) field.forceActiveFocus()

        Bigscreen.BackHandler.enabled: keyboard.opened
        Bigscreen.BackHandler.onActivated: keyboard.close()

        contentItem: Column {
            QQC2.Label {
                width: keys.width
                text: field.text || field.placeholderText
                elide: Text.ElideLeft
                padding: 10
            }
            GridView {
                id: keys
                width: 10 * cellWidth
                height: 4 * cellHeight
                cellWidth: 58
                cellHeight: 51
                interactive: false
                keyNavigationEnabled: true
                model: "abcdefghijklmnopqrstuvwxyz0123456789".split("").concat(
                    [i18n("Space"), i18n("Delete"), i18n("Clear"), i18n("Done")])
                function applyKey(index) {
                    if (index < 36) {
                        field.insert(field.cursorPosition, String(model[index]));
                    } else if (index === 36) {
                        field.insert(field.cursorPosition, " ");
                    } else if (index === 37) {
                        field.remove(Math.max(0, field.cursorPosition - 1), field.cursorPosition);
                    } else if (index === 38) {
                        field.clear();
                    } else {
                        keyboard.close();
                    }
                }
                Keys.onPressed: event => {
                    if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Select, Qt.Key_Space].includes(event.key)) {
                        event.accepted = true;
                        if (!event.isAutoRepeat) {
                            keys.applyKey(keys.currentIndex);
                        }
                    }
                }
                delegate: QQC2.Button {
                    required property string modelData
                    required property int index
                    width: keys.cellWidth
                    height: keys.cellHeight
                    text: modelData
                    highlighted: keys.currentIndex === index
                    focusPolicy: Qt.NoFocus
                    onClicked: keys.applyKey(index)
                }
            }
        }
    }
}
