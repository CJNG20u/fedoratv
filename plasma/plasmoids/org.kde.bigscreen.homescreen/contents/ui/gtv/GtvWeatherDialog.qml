// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
// 10-foot weather location picker: type a city, pick a geocoded match,
// toggle °F / °C, Save. The header updates immediately on save.
//
// D-pad: field -> matches -> °F/°C -> Save/Cancel (Up/Down between groups,
// Left/Right inside a group). OK on a match selects it and jumps to Save.
// Back/Esc closes without saving.

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Window
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.bigscreen as Bigscreen

QQC2.Popup {
    id: dialog

    // GtvWeather instance that owns the settings
    property var weather: null
    // Item to give focus back to when closed
    property Item returnTo: null

    property var results: []
    property var selected: null        // { name, label, latitude, longitude }
    property string unit: "F"
    property string status: ""
    property int searchSerial: 0

    readonly property real u: Math.max(0.6, Screen.height / 1080)

    anchors.centerIn: parent
    width: Math.min(900 * u, parent ? parent.width * 0.8 : 900 * u)
    modal: true
    focus: true
    padding: 40 * u
    closePolicy: QQC2.Popup.CloseOnEscape | QQC2.Popup.CloseOnPressOutside

    onOpened: {
        unit = weather ? weather.unit : "F";
        cityField.text = weather ? weather.city : "";
        selected = weather && !isNaN(weather.lat)
            ? { name: weather.city, label: weather.city, latitude: weather.lat, longitude: weather.lon }
            : null;
        results = [];
        status = "";
        search(cityField.text);
        cityField.forceActiveFocus();
        cityField.selectAll();
    }
    onClosed: if (returnTo) returnTo.forceActiveFocus()

    function search(text) {
        const serial = ++searchSerial;
        const q = String(text || "").trim();
        if (q.length < 2) {
            results = [];
            status = q.length ? i18n("Keep typing…") : "";
            return;
        }
        status = i18n("Searching…");
        weather.geocode(q, (list, err) => {
            if (serial !== dialog.searchSerial) {
                return;     // a newer search is running
            }
            dialog.results = list;
            dialog.status = list.length ? "" : (err ? i18n("Can't reach the weather service") : i18n("No matching cities"));
            matchList.currentIndex = 0;
        });
    }

    function pick(r) {
        Bigscreen.NavigationSoundEffects.playClickedSound();
        selected = r;
        cityField.text = r.name;
        searchDebounce.stop();
        saveButton.forceActiveFocus();
    }

    function save() {
        const typed = cityField.text.trim();
        let choice = selected;
        // Typed something new without picking from the list: take the best match
        if (!choice || typed.toLowerCase() !== String(choice.name).toLowerCase()) {
            choice = results.length > 0 ? results[0] : null;
        }
        if (!choice) {
            status = i18n("Pick a city from the list first");
            cityField.forceActiveFocus();
            return;
        }
        Bigscreen.NavigationSoundEffects.playClickedSound();
        weather.apply(choice.name, unit, choice.latitude, choice.longitude);
        close();
    }

    Timer {
        id: searchDebounce
        interval: 450
        onTriggered: dialog.search(cityField.text)
    }

    // Back / Esc anywhere in the dialog closes it
    function handleBack(event) {
        if (event.key === Qt.Key_Back || event.key === Qt.Key_Escape) {
            dialog.close();
            event.accepted = true;
        }
    }

    QQC2.Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6) }
    background: Kirigami.ShadowedRectangle {
        radius: 28 * dialog.u
        color: "#1b1e25"
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.12)
        shadow.size: 48 * dialog.u
        shadow.color: Qt.rgba(0, 0, 0, 0.6)
    }

    contentItem: ColumnLayout {
        spacing: 22 * dialog.u

        RowLayout {
            spacing: 16 * dialog.u
            Kirigami.Icon {
                Layout.preferredWidth: 44 * dialog.u
                Layout.preferredHeight: 44 * dialog.u
                source: dialog.weather ? dialog.weather.iconName : "weather-none-available"
            }
            QQC2.Label {
                Layout.fillWidth: true
                text: i18n("Weather location")
                color: "white"
                font.pixelSize: 36 * dialog.u
            }
        }

        // City name field
        QQC2.TextField {
            id: cityField
            Layout.fillWidth: true
            Layout.preferredHeight: 72 * dialog.u
            placeholderText: i18n("Type a city name")
            placeholderTextColor: Qt.rgba(1, 1, 1, 0.4)
            color: "white"
            font.pixelSize: 30 * dialog.u
            leftPadding: 28 * dialog.u
            rightPadding: 28 * dialog.u
            inputMethodHints: Qt.ImhNoPredictiveText
            background: Rectangle {
                radius: height / 2
                color: Qt.rgba(1, 1, 1, cityField.activeFocus ? 0.14 : 0.08)
                border.width: cityField.activeFocus ? 2.5 * dialog.u : 1
                border.color: cityField.activeFocus ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.15)
            }
            onTextEdited: searchDebounce.restart()
            // Enter: search now; if the list already matches what was typed, go to it
            function submit() {
                searchDebounce.stop();
                if (dialog.results.length > 0 && text.trim().toLowerCase() === String(dialog.results[0].name).toLowerCase()) {
                    matchList.forceActiveFocus();
                } else {
                    dialog.search(text);
                }
            }
            Keys.onReturnPressed: submit()
            Keys.onEnterPressed: submit()
            Keys.onDownPressed: {
                Bigscreen.NavigationSoundEffects.playMovingSound();
                if (matchList.count > 0) {
                    matchList.forceActiveFocus();
                } else {
                    (dialog.unit === "C" ? unitC : unitF).forceActiveFocus();
                }
            }
            Keys.onPressed: (event) => dialog.handleBack(event)
        }

        QQC2.Label {
            Layout.fillWidth: true
            visible: text.length > 0
            text: dialog.status
            color: "#9aa0a6"
            font.pixelSize: 20 * dialog.u
        }

        // Geocoded matches
        ListView {
            id: matchList
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(count, 5) * (64 * dialog.u + spacing)
            visible: count > 0
            clip: true
            spacing: 6 * dialog.u
            model: dialog.results
            keyNavigationEnabled: true
            highlightMoveDuration: 120

            Keys.onUpPressed: (event) => {
                Bigscreen.NavigationSoundEffects.playMovingSound();
                if (currentIndex === 0) {
                    cityField.forceActiveFocus();
                } else {
                    decrementCurrentIndex();
                }
                event.accepted = true;
            }
            Keys.onDownPressed: (event) => {
                Bigscreen.NavigationSoundEffects.playMovingSound();
                if (currentIndex === count - 1) {
                    (dialog.unit === "C" ? unitC : unitF).forceActiveFocus();
                } else {
                    incrementCurrentIndex();
                }
                event.accepted = true;
            }
            Keys.onPressed: (event) => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Select || event.key === Qt.Key_Space) {
                    if (!event.isAutoRepeat && currentIndex >= 0) {
                        dialog.pick(dialog.results[currentIndex]);
                    }
                    event.accepted = true;
                } else {
                    dialog.handleBack(event);
                }
            }

            delegate: Rectangle {
                id: match
                required property var modelData
                required property int index
                readonly property bool lit: ListView.isCurrentItem && matchList.activeFocus
                readonly property bool chosen: !!dialog.selected
                    && Math.abs(dialog.selected.latitude - modelData.latitude) < 1e-4
                    && Math.abs(dialog.selected.longitude - modelData.longitude) < 1e-4
                width: ListView.view.width
                height: 64 * dialog.u
                radius: height / 2
                color: lit ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.05)

                RowLayout {
                    anchors {
                        fill: parent
                        leftMargin: 26 * dialog.u
                        rightMargin: 22 * dialog.u
                    }
                    spacing: 14 * dialog.u
                    Kirigami.Icon {
                        Layout.preferredWidth: 26 * dialog.u
                        Layout.preferredHeight: 26 * dialog.u
                        source: "mark-location"
                        isMask: true
                        color: match.lit ? "#111111" : Qt.rgba(1, 1, 1, 0.7)
                    }
                    QQC2.Label {
                        Layout.fillWidth: true
                        text: match.modelData.label
                        color: match.lit ? "#111111" : "white"
                        font.pixelSize: 24 * dialog.u
                        font.weight: match.lit ? Font.DemiBold : Font.Normal
                        elide: Text.ElideRight
                    }
                    Kirigami.Icon {
                        visible: match.chosen
                        Layout.preferredWidth: 26 * dialog.u
                        Layout.preferredHeight: 26 * dialog.u
                        source: "checkmark"
                        isMask: true
                        color: match.lit ? "#111111" : "white"
                    }
                }
                TapHandler {
                    onTapped: {
                        matchList.currentIndex = match.index;
                        dialog.pick(match.modelData);
                    }
                }
            }
        }

        // Units
        RowLayout {
            spacing: 12 * dialog.u
            QQC2.Label {
                Layout.rightMargin: 8 * dialog.u
                text: i18n("Temperature")
                color: Qt.rgba(1, 1, 1, 0.8)
                font.pixelSize: 24 * dialog.u
            }
            GtvTab {
                id: unitF
                text: "°F"
                selected: dialog.unit === "F"
                KeyNavigation.right: unitC
                KeyNavigation.down: saveButton
                Keys.onUpPressed: (matchList.count > 0 ? matchList : cityField).forceActiveFocus()
                Keys.onBackPressed: dialog.close()
                Keys.onEscapePressed: dialog.close()
                onActivated: dialog.unit = "F"
            }
            GtvTab {
                id: unitC
                text: "°C"
                selected: dialog.unit === "C"
                KeyNavigation.left: unitF
                KeyNavigation.down: saveButton
                Keys.onUpPressed: (matchList.count > 0 ? matchList : cityField).forceActiveFocus()
                Keys.onBackPressed: dialog.close()
                Keys.onEscapePressed: dialog.close()
                onActivated: dialog.unit = "C"
            }
        }

        // Buttons
        RowLayout {
            Layout.topMargin: 8 * dialog.u
            Layout.alignment: Qt.AlignRight
            spacing: 12 * dialog.u
            GtvTab {
                id: cancelButton
                text: i18n("Cancel")
                KeyNavigation.right: saveButton
                Keys.onUpPressed: (dialog.unit === "C" ? unitC : unitF).forceActiveFocus()
                Keys.onBackPressed: dialog.close()
                Keys.onEscapePressed: dialog.close()
                onActivated: dialog.close()
            }
            GtvTab {
                id: saveButton
                text: i18n("Save")
                iconName: "dialog-ok-apply"
                KeyNavigation.left: cancelButton
                Keys.onUpPressed: (dialog.unit === "C" ? unitC : unitF).forceActiveFocus()
                Keys.onBackPressed: dialog.close()
                Keys.onEscapePressed: dialog.close()
                onActivated: dialog.save()
            }
        }
    }
}
