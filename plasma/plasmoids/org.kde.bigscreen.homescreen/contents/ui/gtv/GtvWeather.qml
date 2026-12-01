// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
// Compact, focusable weather chip for the nav bar (condition icon + "74°F").
// Also owns the weather state:
//   - settings in KConfig ~/.config/fedoratvrc, [Weather] city / unit (F|C) /
//     latitude / longitude; default New York / F. Set from the city picker only.
//   - live data from Open-Meteo (keyless), re-read + re-fetched every 30 minutes
// OK / click = activated() (the homescreen opens the city picker).

import QtQuick
import QtQuick.Window
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasma5support as P5Support

Item {
    id: weather

    signal activated()

    // ---- Settings --------------------------------------------------------
    readonly property string defaultCity: "New York"
    property string city: defaultCity
    property string unit: "F"
    property real lat: NaN
    property real lon: NaN

    // ---- Current conditions ---------------------------------------------------
    property real temperature: NaN
    property int code: -1
    property bool isDay: true
    property bool busy: false
    property string error: ""

    readonly property real u: Math.max(0.6, Screen.height / 1080)
    readonly property bool focused: activeFocus
    readonly property string temperatureText: (isNaN(temperature) ? "--" : Math.round(temperature)) + "°" + unit
    readonly property string iconName: iconFor(code, isDay)
    readonly property string conditionText: describe(code)

    implicitHeight: 52 * u
    implicitWidth: chipRow.implicitWidth + 36 * u
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: i18n("Weather in %1: %2, %3", city, conditionText, temperatureText)

    Keys.onPressed: (event) => {
        if (event.isAutoRepeat) {
            return;
        }
        switch (event.key) {
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Select:
        case Qt.Key_Space:
            event.accepted = true;
            weather.activated();
            break;
        default:
            event.accepted = false;
        }
    }

    // ---- WMO weather code -> Breeze icon / text ----------------------------
    function iconFor(c, day) {
        if (c < 0) return "weather-none-available";
        if (c === 0) return day ? "weather-clear" : "weather-clear-night";
        if (c === 1) return day ? "weather-few-clouds" : "weather-few-clouds-night";
        if (c === 2) return day ? "weather-clouds" : "weather-clouds-night";
        if (c === 3) return "weather-overcast";
        if (c === 45 || c === 48) return "weather-fog";
        if (c >= 51 && c <= 57) return "weather-showers-scattered";
        if (c === 66 || c === 67) return "weather-freezing-rain";
        if (c === 61 || c === 80) return "weather-showers-scattered";
        if ((c >= 61 && c <= 65) || (c >= 80 && c <= 82)) return "weather-showers";
        if (c === 71 || c === 85) return "weather-snow-scattered";
        if ((c >= 71 && c <= 77) || c === 86) return "weather-snow";
        if (c >= 95) return "weather-storm";
        return "weather-clouds";
    }
    function describe(c) {
        if (c < 0) return i18n("Unavailable");
        if (c === 0) return i18n("Clear");
        if (c <= 2) return i18n("Partly cloudy");
        if (c === 3) return i18n("Overcast");
        if (c === 45 || c === 48) return i18n("Fog");
        if (c >= 51 && c <= 57) return i18n("Drizzle");
        if (c >= 61 && c <= 67) return i18n("Rain");
        if (c >= 71 && c <= 77) return i18n("Snow");
        if (c >= 80 && c <= 82) return i18n("Showers");
        if (c === 85 || c === 86) return i18n("Snow showers");
        return i18n("Thunderstorm");
    }

    // ---- Settings storage: KConfig ~/.config/fedoratvrc, group [Weather] -----
    // Read/written with kreadconfig6 / kwriteconfig6 through the executable engine.
    property var pending: ({})
    property int nonce: 0
    P5Support.DataSource {
        id: shell
        engine: "executable"
        onNewData: (sourceName, data) => {
            disconnectSource(sourceName);
            const cb = weather.pending[sourceName];
            delete weather.pending[sourceName];
            if (cb) {
                cb(data["exit code"], String(data["stdout"] || ""));
            }
        }
    }
    function run(cmd, cb) {
        const src = cmd + " # fedoratv-weather " + (++nonce);   // unique source per call
        pending[src] = cb;
        shell.connectSource(src);
    }
    // POSIX single-quoting: the value can never be interpreted by the shell
    function q(value) {
        return "'" + String(value).replace(/'/g, "'\\''") + "'";
    }
    // One line, no control characters, sane length
    function clean(text) {
        return String(text || "").replace(/[\x00-\x1f\x7f]/g, " ").trim().slice(0, 120);
    }
    readonly property string kc: "--file fedoratvrc --group Weather --key"

    function loadConfig() {
        run("for k in city unit latitude longitude; do kreadconfig6 " + kc + ' "$k"; done', function (code, out) {
            weather.applyConfig(out);
        });
    }
    function applyConfig(out) {
        const v = out.split("\n");
        city = clean(v[0]) || defaultCity;
        unit = String(v[1] || "").trim().toUpperCase() === "C" ? "C" : "F";
        const la = parseFloat(v[2]);
        const lo = parseFloat(v[3]);
        const haveCoords = isFinite(la) && isFinite(lo) && Math.abs(la) <= 90 && Math.abs(lo) <= 180;
        lat = haveCoords ? la : NaN;
        lon = haveCoords ? lo : NaN;
        if (haveCoords) {
            fetch();
        } else {
            // First run (or city without coordinates): resolve it once and save
            geocode(city, function (results) {
                weather.applyFirstMatch(results);
            });
        }
    }
    function applyFirstMatch(results) {
        if (results.length > 0) {
            apply(city, unit, results[0].latitude, results[0].longitude);
        } else {
            error = i18n("City not found");
        }
    }
    function saveConfig() {
        const w = "kwriteconfig6 " + kc + " ";
        run(w + "city -- " + q(clean(city))
            + " && " + w + "unit -- " + q(unit === "C" ? "C" : "F")
            + " && " + w + "latitude -- " + q(isFinite(lat) ? lat.toFixed(5) : "")
            + " && " + w + "longitude -- " + q(isFinite(lon) ? lon.toFixed(5) : ""), (code) => {
            if (code !== 0) {
                console.warn("fedoratv: could not save weather settings");
            }
        });
    }

    // Called by the city picker: update the header immediately, persist, re-fetch
    function apply(newCity, newUnit, newLat, newLon) {
        city = clean(newCity) || defaultCity;
        unit = newUnit === "C" ? "C" : "F";
        lat = newLat;
        lon = newLon;
        temperature = NaN;
        code = -1;
        saveConfig();
        fetch();
    }

    // ---- Open-Meteo ---------------------------------------------------------------
    function getJson(url, cb) {
        const xhr = new XMLHttpRequest();
        xhr.onreadystatechange = function () {
            weather.deliver(xhr, cb);
        };
        xhr.open("GET", url);
        xhr.send();
    }
    function deliver(xhr, cb) {
        if (xhr.readyState !== XMLHttpRequest.DONE) {
            return;
        }
        if (xhr.status !== 200) {
            cb(null, "HTTP " + xhr.status);
            return;
        }
        let data = null;
        try {
            data = JSON.parse(xhr.responseText);
        } catch (err) {
            cb(null, String(err));
            return;
        }
        cb(data, "");
    }
    function fetch() {
        if (isNaN(lat) || isNaN(lon)) {
            return;
        }
        busy = true;
        getJson("https://api.open-meteo.com/v1/forecast?latitude=" + lat + "&longitude=" + lon
                + "&current=temperature_2m,weather_code,is_day&timezone=auto&temperature_unit="
                + (unit === "C" ? "celsius" : "fahrenheit"), (data, err) => {
            busy = false;
            if (data && data.current) {
                temperature = Number(data.current.temperature_2m);
                code = Number(data.current.weather_code);
                isDay = Number(data.current.is_day) === 1;
                error = "";
                console.info("fedoratv: weather", city, temperatureText, "code", code);
            } else {
                error = err || i18n("No data");
                console.warn("fedoratv: weather fetch failed:", error);
                retry.restart();
            }
        });
    }
    // Open-Meteo geocoding response -> [{ name, admin1, country, latitude, longitude, label }]
    function toPlaces(data) {
        const out = [];
        for (const r of ((data && data.results) || [])) {
            out.push({
                name: r.name,
                admin1: r.admin1 || "",
                country: r.country || r.country_code || "",
                latitude: r.latitude,
                longitude: r.longitude,
                label: [r.name, r.admin1, r.country || r.country_code].filter(Boolean).join(", ")
            });
        }
        return out;
    }
    // results: [{ name, admin1, country, latitude, longitude, label }]
    function geocode(query, cb) {
        const q = String(query || "").trim();
        if (q.length < 2) {
            cb([]);
            return;
        }
        getJson("https://geocoding-api.open-meteo.com/v1/search?count=8&language=en&format=json&name="
                + encodeURIComponent(q), function (data, err) {
            cb(weather.toPlaces(data), err);
        });
    }

    // Re-read the settings file (picks up manual edits) and re-fetch every 30 minutes
    Timer {
        interval: 30 * 60 * 1000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: weather.loadConfig()
    }
    // Quicker retry after a network error
    Timer {
        id: retry
        interval: 2 * 60 * 1000
        onTriggered: weather.fetch()
    }

    // ---- Chip ---------------------------------------------------------------------
    Kirigami.ShadowedRectangle {
        id: chip
        anchors.fill: parent
        radius: height / 2
        color: weather.focused ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.10)
        border.width: weather.focused ? 0 : 1
        border.color: Qt.rgba(1, 1, 1, 0.10)
        shadow.size: weather.focused ? 18 * weather.u : 0
        shadow.yOffset: weather.focused ? 6 * weather.u : 0
        shadow.color: Qt.rgba(0, 0, 0, 0.45)
        scale: weather.focused ? 1.07 : 1.0
        Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
        Behavior on color { ColorAnimation { duration: 150 } }

        // 2.5px focus ring, same as the nav pills
        Rectangle {
            anchors.fill: parent
            anchors.margins: -4 * weather.u
            radius: height / 2
            color: "transparent"
            border.width: 2.5 * weather.u
            border.color: "#FFFFFF"
            visible: weather.focused
        }

        Row {
            id: chipRow
            anchors.centerIn: parent
            spacing: 10 * weather.u

            Kirigami.Icon {
                anchors.verticalCenter: parent.verticalCenter
                width: 32 * weather.u
                height: width
                source: weather.iconName
                opacity: weather.code < 0 ? 0.6 : 1
            }
            QQC2.Label {
                anchors.verticalCenter: parent.verticalCenter
                text: weather.temperatureText
                color: weather.focused ? "#111111" : Qt.rgba(1, 1, 1, 0.88)
                font.pixelSize: 26 * weather.u
                font.weight: Font.Medium
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        onClicked: {
            weather.forceActiveFocus(Qt.MouseFocusReason);
            weather.activated();
        }
    }
}
