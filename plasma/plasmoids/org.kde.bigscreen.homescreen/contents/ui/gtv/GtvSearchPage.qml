// SPDX-License-Identifier: MIT
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import "games.js" as Games
import "store.js" as Store

FocusScope {
    id: page
    property Item keyboardParent
    property real inset
    property real sideMargin
    property real posterWidth
    property real posterHeight
    property var apps: []
    property var games: []
    property var gameSettings: Games.normalize({})
    property var storeData: ({ featured: [], installed: [] })
    readonly property var gameResults: Games.searchResults(games, results.steam || [], gameSettings, term)
    readonly property var appResults: Store.searchApplications(storeData, apps, term, games)
    property var history: []
    property var request
    property var cancel
    property var activeRequests: ({})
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

    function restoreStoreFocus(uid, target) {
        if (!visible) {
            return;
        }
        if (target?.visible && target.modelData?.uid === uid) {
            target.forceActiveFocus();
            return;
        }
        for (const row of sections().slice(2)) {
            const index = row.model?.findIndex(item => item?.uid === uid) ?? -1;
            if (index >= 0) {
                row.currentIndex = index;
                row.forceActiveFocus();
                return;
            }
        }
        focusFirst();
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
        deadline.stop();
        if (cancel) {
            Object.values(activeRequests).forEach(cancel);
        }
        activeRequests = {};
        pending = 0;
    }

    function scheduleSearch() {
        cancelSearch();
        results = {};
        errors = 0;
        if (term && visible) {
            delay.restart();
        }
    }

    onTermChanged: scheduleSearch()
    onVisibleChanged: scheduleSearch()
    Component.onDestruction: cancelSearch()

    function acceptResponse(revision, key, provider, code, output) {
        if (revision !== generation || !visible) {
            return;
        }
        delete activeRequests[provider];
        --pending;
        if (!pending) {
            deadline.stop();
        }
        try {
            const items = code === 0 ? JSON.parse(output) : null;
            if (!Array.isArray(items)) {
                throw new Error("Invalid search response");
            }
            const keyField = provider === "steam" ? "appid" : "id";
            const unique = new Map();
            for (const item of items.slice(0, 30)) {
                if (typeof item?.[keyField] === "string" && item[keyField]
                        && !unique.has(item[keyField])) {
                    unique.set(item[keyField], item);
                }
            }
            const matches = Array.from(unique.values());
            results = Object.assign({}, results, { [provider]: matches });
            cache[key][provider] = { time: Date.now(), items: matches };
        } catch (_) {
            ++errors;
        }
    }

    Timer {
        id: delay
        interval: 320
        onTriggered: {
            const queryText = page.term;
            const revision = page.generation;
            const key = "$" + queryText;
            if (!page.cache[key]) {
                const keys = Object.keys(page.cache);
                if (keys.length >= 20) {
                    delete page.cache[keys[0]];
                }
                page.cache[key] = {};
            }
            const providers = ["movie", "series", "youtube", "steam"];
            const cached = page.cache[key];
            const missing = providers.filter(provider => {
                var hit = cached[provider];
                if (hit && Date.now() - hit.time < 300000) {
                    page.results = Object.assign({}, page.results, { [provider]: hit.items });
                    return false;
                }
                return true;
            });
            page.pending = missing.length;
            if (page.pending) {
                deadline.restart();
            }
            for (const provider of missing) {
                var source = page.request(provider, queryText, (code, output) =>
                    page.acceptResponse(revision, key, provider, code, output));
                page.activeRequests[provider] = source;
            }
        }
    }

    Timer {
        id: deadline
        interval: 15000
        onTriggered: {
            page.errors += page.pending;
            page.cancelSearch();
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
                objectName: "universalSearchField"
                keyboardParent: page.keyboardParent
                Layout.leftMargin: page.sideMargin
                Layout.rightMargin: page.sideMargin
                Layout.fillWidth: true
                placeholderText: i18n("Search movies, series, YouTube, apps and Steam games")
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
                    { label: i18n("Installed applications"), kind: "apps" },
                    { label: i18n("Store applications"), kind: "store" },
                    { label: i18n("My games"), kind: "games" },
                    { label: i18n("Steam catalog"), kind: "steam" }
                ]
                delegate: GtvRow {
                    id: row
                    required property var modelData
                    objectName: "searchRow-" + modelData.kind
                    title: modelData.label
                    sideMargin: page.sideMargin
                    cardWidth: page.posterWidth
                    cardHeight: page.posterHeight
                    model: {
                        switch (modelData.kind) {
                        case "history": return page.term ? [] : page.history;
                        case "apps": return page.appResults.installed;
                        case "store": return page.appResults.available;
                        case "games": return page.gameResults.local;
                        case "steam": return page.gameResults.steam;
                        default: return page.results[modelData.kind] || [];
                        }
                    }
                    delegate: {
                        switch (modelData.kind) {
                        case "history": return historyCard;
                        case "apps":
                        case "store":
                        case "steam":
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
