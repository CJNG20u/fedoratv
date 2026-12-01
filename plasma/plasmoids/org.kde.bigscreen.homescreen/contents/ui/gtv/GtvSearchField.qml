// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import org.kde.bigscreen as Bigscreen

QQC2.TextField {
    id: field
    property Item keyboardParent
    property bool extendedKeyboard: false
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
        property int layout: 0
        readonly property var alphabets: [
            "abcdefghijklmnopqrstuvwxyz0123456789",
            "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789",
            "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~"
        ]
        id: keyboard
        parent: field.keyboardParent || QQC2.Overlay.overlay
        anchors.centerIn: parent
        modal: true
        focus: true
        closePolicy: QQC2.Popup.CloseOnEscape | QQC2.Popup.CloseOnPressOutside
        onOpened: {
            layout = 0;
            keys.currentIndex = 0;
            keys.forceActiveFocus();
        }
        onClosed: if (field.visible) field.forceActiveFocus()

        Bigscreen.BackHandler.enabled: keyboard.opened
        Bigscreen.BackHandler.onActivated: keyboard.close()

        contentItem: Column {
            QQC2.Label {
                width: keys.width
                text: field.displayText || field.placeholderText
                elide: Text.ElideLeft
                padding: 10
            }
            GridView {
                id: keys
                width: 10 * cellWidth
                height: Math.ceil(count / 10) * cellHeight
                cellWidth: 58
                cellHeight: 51
                interactive: false
                keyNavigationEnabled: true
                readonly property var characters: keyboard.alphabets[keyboard.layout].split("")
                model: characters.concat([i18n("Space"), i18n("Delete"), i18n("Clear"), i18n("Done")],
                    field.extendedKeyboard ? [i18n("Layout")] : [])
                function applyKey(index) {
                    const action = index - characters.length;
                    if (action < 0) {
                        field.insert(field.cursorPosition, String(model[index]));
                    } else if (action === 0) {
                        field.insert(field.cursorPosition, " ");
                    } else if (action === 1) {
                        field.remove(Math.max(0, field.cursorPosition - 1), field.cursorPosition);
                    } else if (action === 2) {
                        field.clear();
                    } else if (action === 3) {
                        keyboard.close();
                    } else {
                        keyboard.layout = (keyboard.layout + 1) % keyboard.alphabets.length;
                        keys.currentIndex = keys.count - 1;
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
                    onPressed: keys.currentIndex = index
                    focusPolicy: Qt.NoFocus
                    onClicked: keys.applyKey(index)
                }
            }
        }
    }
}
