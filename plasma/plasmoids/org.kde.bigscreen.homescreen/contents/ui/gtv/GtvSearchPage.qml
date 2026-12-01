// SPDX-License-Identifier: MIT
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import org.kde.bigscreen as Bigscreen

FocusScope {
    id: page
    property Item keyboardParent
    property real inset
    property real sideMargin
    property real posterWidth
    property real posterHeight
    property var apps: []
    property var games: []
    property var history: []
    property var request
    property var cancel
    property var activeRequests: []
    property Component titleDelegate
    property Component videoDelegate
    property Component appDelegate
    property var ensureVisible
    readonly property alias keyboardOpen: query.keyboardOpen
    property int generation: 0
    property var cache: ({})
    property var results: ({})
    property int pending: 0
    property int errors: 0
    readonly property string term: query.text.trim().toLowerCase()
    signal remember(string term)
    signal clearHistory()

    function focusFirst() {
        flick.contentY = 0;
        query.forceActiveFocus();
        return true;
    }

    function matches(items) {
        return term ? items.filter(app => app.name.toLowerCase().includes(term)).slice(0, 30) : [];
    }

    function sections() {
        const rows = [query, historyButton];
        for (let i = 0; i < resultsRepeater.count; ++i) {
            const row = resultsRepeater.itemAt(i);
            if (row && row.visible) {
                rows.push(row);
            }
        }
        return rows;
    }

    function move(from, step) {
        const rows = sections();
        const next = rows[rows.indexOf(from) + step];
        if (next) {
            next.forceActiveFocus();
            flick.contentY = next === query || next === historyButton ? 0 : flick.contentY;
        }
    }

    function cancelSearch() {
        ++generation;
        delay.stop();
        if (cancel) {
            activeRequests.forEach(cancel);
        }
        activeRequests = [];
    }

    onTermChanged: {
        cancelSearch();
        results = {};
        errors = 0;
        pending = 0;
        if (term && visible) {
            delay.restart();
        }
    }
    onVisibleChanged: {
        cancelSearch();
        if (visible && term) {
            delay.restart();
        }
    }

    Timer {
        id: delay
        interval: 320
        onTriggered: {
            const queryText = page.term;
            const generation = page.generation;
            const key = "$" + queryText;
            const cached = page.cache[key];
            page.pending = 0;
            page.errors = 0;
            if (cached && Date.now() - cached.time < 300000) {
                page.results = cached.items;
                return;
            }
            page.pending = 3;
            page.results = {};
            for (const provider of ["movie", "series", "youtube"]) {
                const source = page.request(provider, queryText, (code, out) => {
                    if (generation !== page.generation) {
                        return;
                    }
                    --page.pending;
                    if (code === 0) {
                        page.results = Object.assign({}, page.results, { [provider]: JSON.parse(out) });
                    } else {
                        ++page.errors;
                    }
                    if (!page.pending && !page.errors) {
                        if (Object.keys(page.cache).length >= 20) {
                            page.cache = {};
                        }
                        page.cache[key] = { time: Date.now(), items: page.results };
                    }
                });
                page.activeRequests.push(source);
            }
        }
    }

    Flickable {
        id: flick
        anchors.fill: parent
        anchors.topMargin: page.inset
        clip: true
        contentWidth: width
        contentHeight: column.implicitHeight + 30
        boundsBehavior: Flickable.StopAtBounds

        ColumnLayout {
            id: column
            width: flick.width
            spacing: 16
            GtvSearchField {
                id: query
                keyboardParent: page.keyboardParent
                Layout.leftMargin: page.sideMargin
                Layout.rightMargin: page.sideMargin
                Layout.fillWidth: true
                placeholderText: i18n("Search movies, series, YouTube, apps and games")
                maximumLength: 150
                onNavigateDown: page.move(query, 1)
            }
            Controls.Button {
                id: historyButton
                Layout.leftMargin: page.sideMargin
                text: i18n("Clear History")
                onClicked: page.clearHistory()
                Keys.onUpPressed: page.move(historyButton, -1)
                Keys.onDownPressed: page.move(historyButton, 1)
                Keys.onPressed: event => {
                    if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Select].includes(event.key) && !event.isAutoRepeat) {
                        event.accepted = true;
                        page.clearHistory();
                    }
                }
            }
            Controls.Label {
                Layout.leftMargin: page.sideMargin
                visible: page.pending > 0 || page.errors > 0
                text: page.pending ? i18n("Searching…") : i18n("Some search providers are unavailable.")
            }
            Repeater {
                id: resultsRepeater
                model: [
                    { label: i18n("Recent searches"), kind: "history" },
                    { label: i18n("Movies"), kind: "movie" },
                    { label: i18n("Series"), kind: "series" },
                    { label: i18n("YouTube"), kind: "youtube" },
                    { label: i18n("Applications"), kind: "apps" },
                    { label: i18n("Games"), kind: "games" }
                ]
                delegate: GtvRow {
                    id: row
                    required property var modelData
                    title: modelData.label
                    sideMargin: page.sideMargin
                    cardWidth: page.posterWidth
                    cardHeight: page.posterHeight
                    model: {
                        switch (modelData.kind) {
                        case "history": return page.term ? [] : page.history;
                        case "apps": return page.matches(page.apps);
                        case "games": return page.matches(page.games);
                        default: return page.results[modelData.kind] || [];
                        }
                    }
                    delegate: {
                        switch (modelData.kind) {
                        case "history": return historyCard;
                        case "apps":
                        case "games": return page.appDelegate;
                        case "youtube": return page.videoDelegate;
                        default: return page.titleDelegate;
                        }
                    }
                    onNavigateUp: page.move(row, -1)
                    onNavigateDown: page.move(row, 1)
                    onGotFocus: {
                        page.ensureVisible(flick, row, 0);
                        if (page.term) {
                            page.remember(query.text.trim());
                        }
                    }
                }
            }
        }
    }

    Component {
        id: historyCard
        GtvCard {
            required property string modelData
            required property int index
            cardWidth: page.posterWidth
            cardHeight: page.posterHeight
            text: modelData
            iconSource: "search"
            onActivated: {
                query.text = modelData;
                query.forceActiveFocus();
            }
        }
    }
}
